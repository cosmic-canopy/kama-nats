# Roadmap

Where this is, 2026-12-28: 0.1.0 is written and not yet published. Core NATS, JetStream and key-value buckets are done, on
kama v0.9.1331 (the floor and CI's pin). What each does is in [README.md](../README.md); this file has what comes next,
and why things are as they are.

On macOS arm64 everything passed on that day: the unit tests, all 88 live runs (eleven groups, nats-server 2.11, 2.12, 2.14
and 2.15, debug and release), the README's programs and the examples.

## Before 0.1.0 is published

1. **One CI run that is green throughout**: <https://github.com/cosmic-canopy/kama-nats/actions>. On Linux x64 every job has
   passed, unit and live against all four servers (commits 8af9037 and 4361d2f). In both runs GitHub had no Mac to give
   the macOS unit job and cancelled it, which marks the run as failed; the job had passed on 961a4e9, with the same `src/`.
   "Re-run failed jobs" on the run's page tries again, and so does the next push.
2. The version's date in CHANGELOG.md, in place of "Unreleased".
3. `kama publish kama.json --dry-run`, read through. It needs everything committed, and lists what would ship.
4. Publishing itself, which only the owner decides.

## Next, in the order their use suggests

| | what | notes |
|---|---|---|
| 1 | Object store | ADR-20. Chunks in a stream, metadata like a bucket's; the digest is SHA-256, which `std::digest` has |
| 2 | Services (micro) | ADR-32. Queue subscriptions with `$SRV` discovery and statistics |
| 3 | Direct get in batches, and a request with many answers | ADR-31, ADR-47. The first makes reading many keys one round trip |
| 4 | Atomic batch publish | ADR-50, server 2.12 |
| 5 | Priority groups and pinned consumers | ADR-42, server 2.11 |
| 6 | KV buckets that mirror or source others | |
| 7 | WebSocket connections | `ws://` and `wss://` are refused by name until then |
| 8 | Windows | nothing here is known to stand in the way, and nothing has been tried |

**To begin the object store**, read ADR-20 and `jetstream/object.go` of nats.go v1.56.0. A module of its own, `src/object/`,
public in kama.json, on what is here: `Bucket.make` in `src/kv/kv.kama` shows a stream made from a bucket's settings,
`JetStream.startPublish` sends many messages without waiting for each, `JetStream.ordered` reads the chunks back, and a purge
takes a subject. What must agree with every other client:

- the stream is `OBJ_<bucket>`, with the subjects `$O.<bucket>.C.>` for chunks and `$O.<bucket>.M.>` for metadata;
- an object's chunks, 128 KiB each unless it says otherwise, are all published to `$O.<bucket>.C.<nuid>`;
- its metadata is JSON, published to `$O.<bucket>.M.<name>` with `Nats-Rollup: sub`, the name in URL-safe base64 with padding;
- its digest is `SHA-256=` and the hash in the same base64.

`std::encoding::base64::encodeUrl` leaves the padding out and `decodeUrl` refuses it, so it has to be added and taken off
here: without it, no other client finds the object. Take the test vectors from nats.go.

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
- **Configurations keep what they do not know.** A stream's configuration read from a newer server and written back loses
  nothing, and `setField` reaches a setting this client has no name for.

### Key-value buckets

- **Reads go to any replica**, as every client's do. `setReadFromLeader` is for reading one's own writes.
- **`get` answers `None` for a key that was never there and for one that is deleted.** `history` tells them apart.

## How it is tested

- `tools/test.sh`: the pure layers and the connection's state. The parser meets every cut in the middle of a frame, and the
  nkey vectors are OpenSSL's. The driver runs against a server that is played on loopback, slow or odd as no real one is
  on demand, and JetStream's readers against one played in memory, which loses, repeats and refuses at the worst moment.
- `tools/test-integration.sh`: eleven groups against four server versions, debug and release. They kill and restart
  servers under load, freeze one so that only the connection is lost, stop a stream's leader twice in a cluster of three, and
  let credentials expire and be renewed.
- `tools/check-readme.sh` and `tools/check-examples.sh`: every program a reader may copy.
