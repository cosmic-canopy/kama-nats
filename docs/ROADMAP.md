# Roadmap

Where this is, 2026-12-29: 0.1.0 is finished: core NATS, JetStream, key-value buckets, object stores and services, on kama
v0.9.1331 (the floor and CI's pin). What each does is in [README.md](../README.md); this file has what comes next, and why
things are as they are.

The tag `v0.1.0` is the commit that is published. The owner has the registry publish it, from a machine that has
`../kama-registry`; <https://registry.kama-lang.org/@kama/nats/index.json> tells whether that has been done.

On macOS arm64 everything passed on that day: the unit tests, all 104 live runs (thirteen groups, nats-server 2.11, 2.12, 2.14
and 2.15, debug and release), the README's programs and the examples. The unit tests, and the check the registry makes of a
package, passed with kama's newest build too (`0.9.1331+gb668f5aa`).

## Next, in the order their use suggests

| | what | notes |
|---|---|---|
| 1 | Direct get in batches, and a request with many answers | ADR-31, ADR-47. The first makes reading many keys one round trip. `Discovery.gather` (`src/service/discovery.kama`) is the second already, for services alone: it goes when there is one for all |
| 2 | Atomic batch publish | ADR-50, server 2.12 |
| 3 | Priority groups and pinned consumers | ADR-42, server 2.11 |
| 4 | KV buckets that mirror or source others | |
| 5 | WebSocket connections | `ws://` and `wss://` are refused by name until then |
| 6 | Windows | nothing here is known to stand in the way, and nothing has been tried |

### The first of them: where it starts

Read on 2026-12-29: ADR-31, ADR-47, orbit.go's `jetstreamext/getbatch.go` and `natsext/requestmany.go` (nats.go itself has
neither), and `getDirectRequest` and `getDirectMulti` in nats-server's `server/stream.go`. Then all four servers were asked.

**A request with many answers** is `Client`'s: a subscription to an inbox, which the caller reads and drops when it has enough.
ADR-47's sentinel needs no callback here. What is left is a longest wait, a wait after the last answer, a number of answers,
`NoResponders`, and `Disconnected` when the connection was lost meanwhile. `Discovery.gather` has all but the number.

**Direct gets in batches** are two requests to `$JS.API.DIRECT.GET.<stream>`: up to `batch` messages from a sequence or a time, of
one subject or pattern (`next_by_subj`); and the last message of each of many subjects (`multi_last`). What the servers do:

- The answers end with a status 204 `EOB`. Nothing found is one 404 instead, but a page past the end of `multi_last` is an `EOB`.
- `Nats-Num-Pending` cannot be trusted. On a message, 2.11 counts the message itself and later servers do not. On the `EOB` of a
  `multi_last` that a limit ended, 2.11 says one too few: 0 when one is left. Whoever pages until 0 loses it there.
- `Nats-Last-Sequence` is right in all: the sequence of the message before, 0 on the first. It shows a message that was dropped.
- There is no flow control, and the server's own limit is 64 MiB, which is a subscription's too. So we always say `max_bytes`. The
  message that passes it is still sent, so there is always one.
- `multi_last` takes patterns, names each subject once, and answers 413 when more than 1,024 subjects match, whatever `batch` or
  `seq` say. More named ones can be asked for in parts; a wider pattern cannot, and is a consumer's work.
- `up_to_seq`, with which ADR-31 pages, loses keys: one that is written between two pages has no message left before the limit when
  the bucket keeps one revision, and is then in neither page. For keys that are named, ask again for those not yet answered.
- `batch` needs a sequence, a time or a subject beside it (408), though ADR-31 says that 1 is the default. A negative one is taken.
- These requests go to the stream's own subject. Someone who may only use `DIRECT.GET.<stream>.<subject>` is refused, and gets no
  answer. A stream without `allow_direct` has nobody there: 503.

**To be decided**: whether a bucket gets `getMany(keys:)` alone or also the values of a pattern, with a consumer when there are more than
1,024; and what `setReadFromLeader` means for it, as only single gets can be sent to the leader.

Not planned: push consumers. nats.go still has them, but a pull consumer does what they do and is never sent more than it asked
for. One that exists is listed and reported (`ConsumerInfo.isPush`); it cannot be read.

## Decisions

nats.go v1.56.0 is the model; the ADRs of nats-io/nats-architecture-and-design, the authority. Each entry says what differs.

### The connection

- **One isolate owns the socket; everyone else appends to a buffer.** A publisher writes its whole frame under the one lock
  and goes on; the driver takes everything that is there and writes it at once. The lock is never held over a network wait.
- **Nothing handed to the operating system is sent twice.** After a reconnect only messages of which no byte was written go
  out. nats.go does the same with its pending buffer.
- **Reconnecting never gives up** (nats.go: 60 attempts), since a long-running service that stops trying needs a person.
  Rounds wait 100 ms, doubling to 8 s, half of it random, so that a cluster's clients do not all return at once.
  `setMaxReconnects` counts rounds over all servers, not attempts for each.
- **A refused login is tried again** (nats.go closes after the same refusal twice): a `.creds` file is renewed in place, and
  is read again at every connect. The `ConnectFailed` event carries the refusal, so an application can decide otherwise.
- **The pending limit is 8 MiB, connected or not**, and a full buffer makes a publisher wait up to 10 s, then fail. nats.go
  blocks for ever while connected, and fails at once while not.
- **A subscription holds 65,536 messages or 64 MiB** (nats.go: 500,000 and 64 MiB). When full it drops the newest, as nats.go
  does.
- **Connect timeout 5 s a server** (nats.go: 2 s), which a TLS handshake over a slow link needs. Pings are nats.go's: every
  2 minutes, 2 unanswered.
- **A message may be 64 MiB at most**, whatever the server says, so that a hostile server cannot name a size and have it
  allocated. `setMaxMessage` raises it.
- **A login in a URL goes before one that is set**, being that server's own. Of those that are set, the last wins. A server
  that the cluster tells of gets the login, the TLS setting and the TLS name of the one it was learnt from. When that
  connection was over TLS, the others must offer it too, though nobody asked for TLS: the login would go out in the clear.
- **A message whose headers cannot be read is handed out without them**, with a `BadHeaders` event. The server passes on what
  a publisher sent, so ending the connection, as any other broken frame does, would let one publisher cut off every
  subscriber.
- **Bytes that arrive in clear with the server's INFO, before a TLS handshake, end the connection**: they could have been
  put there by someone in between.
- **Requests share one wildcard subscription.** One that is waiting when the connection goes keeps waiting, for the answer
  may still come; its timeout ends it. A `flush` fails instead, as it can no longer say what it was asked.
- **A refused subscription ends with the server's error**, and a request whose publish or inbox is refused fails at once. When it
  is the inbox, so does every later request until the next connection, instead of timing out. A refused publish has nobody
  waiting, so it is a `Refused` event.
- **Header names are case-sensitive**, as in nats.go and unlike HTTP.
- **Post-quantum nkeys are refused** by name: `@kama/sodium` has no such signature yet.

### JetStream

- **A publish that finds nobody there is tried 3 times, 250 ms apart**, as in nats.go. `startPublish` is not tried again (nats.go's
  is): its `wait` says `NoResponders`, and the caller has the message. A timeout is never tried again by
  itself: the message may be stored, and only the caller knows whether it has an id.
- **Only pull consumers are read.** They are always made with a name, the client's own when none is given, so that a create
  that is sent again finds the same one.
- **`messages()` asks for 500 at a time**, for 30 s, with a heartbeat every 15 s, and asks for more at half. It never asks
  while disconnected, and asks again after a reconnect. A consumer's new leader knows nothing of what the old one was asked, so
  a leader that dies is noticed after two heartbeats, as in nats.go; `ConsumeOptions.setExpires` makes them shorter.
- **Messages a dropped `Batch` had not handed out are not `nak`ed.** They come again after the ack wait. A `nak` for each would
  have them redelivered at once to a program that has just shown it does not want them.
- **Ordered consumers** are ephemeral, unacknowledged, in memory, with one replica, and go away after 5 idle minutes. A gap, a
  silence, or a heartbeat that has counted more than came makes a new one from the message after the last. So does every
  reconnect: what the old consumer gave to the lost connection it will not give again. The heartbeat is 5 s, as for nats.go's
  watchers, so the death of the consumer's server costs 10 s. A replacement has 2 s to be made
  before another is asked for: after a server was killed, nats-server 2.12 went on giving it every third consumer for 45 s
  and more, and then nobody answers (2.15 stopped within 5 s). The first consumer of a reader, a watch or `keys` has the
  whole timeout, once: then the caller is told `Timeout`, and may ask again.
- **`fetchNoWait` ends within about 2 s when the server says nothing.** A consumer with too many messages unacknowledged keeps
  such a request without a word, so after a quiet second the consumer is asked for, and then there is nothing now.
- **Of a header that a server adds, the last of its name counts** (nats.go: the first). A direct answer is the message with the
  server's headers after those its publisher wrote, which may have the same names: a stream's republishing writes them. A key's
  value would else be read as another's, at another revision. The publisher's stay in `headers()`, as `getMessage` has them.
- **Configurations keep what they do not know.** A stream's configuration read from a newer server and written back loses
  nothing, and `setField` reaches a setting this client has no name for.

### Key-value buckets

- **Reads go to any replica**, as every client's do. `setReadFromLeader` is for reading one's own writes.
- **`get` answers `None` for a key that was never there and for one that is deleted.** `history` tells them apart.

### Object stores

ADR-20, with nats.go's names on the wire: the stream `OBJ_<bucket>`, chunks at `$O.<bucket>.C.<nuid>`, metadata at
`$O.<bucket>.M.<name>`, the name and the digest in URL-safe base64 with its padding.

- **Objects are published to `$O.…` as it is, in a JetStream domain too**, unlike keys. nats-server lets a domain's API carry
  `$KV.>`, but for objects `$OBJ.>`, which nobody uses: a put by way of the API finds no responders.
- **Two writers of one name leave nothing behind.** Metadata is published expecting the sequence of what it replaces, and
  on a conflict what is there now is read, and replaced in its turn. In nats.go the chunks of whoever loses stay for ever.
- **Metadata without an answer is published again**, up to 3 times, with a message id of its own (the object's would make a
  later `updateMeta` a duplicate). The id tells whether an earlier try was stored. If somebody has replaced it since, the
  put has succeeded and is over: putting it again would name chunks that they have purged. If nobody can say, the chunks
  are left, for an object that is there after all would be empty without them.
- **A chunk that fails ends the put**, and what was sent is purged once nothing is on its way. A chunk sent again would come after
  those behind it.
- **A rename that somebody else's put overtakes is taken back and done again**, as the new name would lead to purged chunks.
- **8 MiB of chunks are on their way at most**, and 500 of them, in either direction, so that is what an object costs in memory.
- **The digest is checked before the last chunk is handed out**, so an object of one chunk is never seen unchecked. An object
  without a digest, or with one that is not SHA-256, is an error.
- **A chunk may take 30 s to come**, which a server's death needs. Meanwhile, whenever the call timeout passes without one, the
  metadata is looked at: an object replaced or deleted under its reader ends it at once.
- **Limits on what a caller or a server says**: a name has 2,048 bytes at most, since the server closes the connection at a
  command of more than 4,096; an id must be one token of a subject; 8 links at most lead to one another.
- **`addLink` may take a deleted object's name**, as the ADR has it and nats.go does not.
- **Metadata that does not read is passed over by `list` and `watch`**: one publisher must not end every watch.
- **`mtime` is not written**, as the ADR says; the time is the message's.

### Services

ADR-32, with nats.go's `micro` as the model, and nats.js's for finding services, which nats.go cannot do.

- **An endpoint is read, not given a handler**, like everything else here. nats.go calls an endpoint's handler for one request at
  a time, so nothing is lost by it; `Endpoint.share` is what there is for more, one subscription in the queue group for each
  reader and one line in the statistics for all. Without a queue group it is refused, as each reader would get every request.
- **A request is over when it is dropped**: that is what the ADR's "when its handler returns" is here. It holds for one that
  was handed to another isolate, too.
- **One isolate for each service answers `$SRV`**, with nine subscriptions as in nats.go, so that a service whose readers are all busy
  is still seen. It costs a thread, which a service, being few and long-lived, can afford.
- **`stop` drains; dropping the service does not wait for the server.** A drain ends with the server's PONG, and a server that is
  frozen sends none. So the drop ends the isolate that answers `$SRV` at once, and only the endpoints are drained.
- **An endpoint whose last reader is dropped is gone from INFO and STATS**, for nobody reads its requests. One that has ended stays,
  for a last look at its numbers. (nats.go removes all at `Stop`.)
- **An error is always told.** A line break in its words becomes a blank, and no words become `error <code>`: refused, as in any
  other header, the caller would wait for an answer until its timeout. (nats.go refuses an empty description.)
- **An error code is a number**, as the ADR has it; nats.go takes any text. One that is not a number reads as 0.
- **What a full endpoint drops is not counted as its error** (nats.go counts the first): `Endpoint.dropped` and the `SlowConsumer` event
  tell. A subject that the server refuses is counted.
- **No callback says that a service has stopped**: its readers are told `Ended`.
- **`Discovery` says `Disconnected` when the connection was lost while it gathered**, not that there are few services. An empty list
  is what nobody's answer means; a service that is there and says nothing cannot be told from none.

## How it is tested

- `tools/test.sh`: the pure layers and the connection's state. The parser meets every cut in the middle of a frame, and the
  nkey vectors are OpenSSL's. The driver runs against a server that is played on loopback, slow or odd as no real one is
  on demand, and JetStream's readers and the object store against one played in memory, which loses, repeats and refuses at the
  worst moment. The object digests are nats.go's own test data, and its regular expression says which versions a service may have.
- `tools/test-integration.sh`: thirteen groups against four server versions, debug and release. They kill and restart
  servers under load, freeze one so that only the connection is lost, stop a stream's leader twice in a cluster of three, and
  let credentials expire and be renewed.
- Once, by hand, on 2026-12-28: objects exchanged with the official `nats` CLI 0.5.2 in both directions, with links and
  metadata, and the streams' configurations compared. They are the same.
- Once, by hand, on 2026-12-29, with the same CLI: `nats micro list`, `ping`, `info`, `request` and `stats` against a service of this
  package, and `Discovery` against the CLI's own demo service.
- `tools/check-readme.sh` and `tools/check-examples.sh`: every program a reader may copy.
