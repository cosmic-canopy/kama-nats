# Roadmap

Where this is, 2026-12-31: 0.3.0 is finished: core NATS, JetStream, key-value buckets, object stores and services, requests with many
answers, stored messages and keys read many at a time, and messages and changes to keys that are kept together or not at all. New since 0.2.0:
readers of one consumer that take turns (priority groups), buckets that mirror others or take from them, and a `close` that loses nothing. Done
since, and in no version yet: another connection when a client asks for it, to the same servers or to others; consumers that begin again;
messages that a stream sends later; publishing to a stream that takes less time, and reading from one that takes less work; and connections over WebSocket. On kama v0.9.1392 (the floor and CI's pin). What each does is in [README.md](../README.md); this file has
what comes next, and why things are as they are.

What the registry has: <https://registry.kama-lang.org/@kama/nats/index.json>. Each version is made from its tag, `v0.1.0` and so on.

On macOS arm64 everything passed on 2026-12-31, on kama 0.9.1392: the unit tests, all 176 live runs (22 groups, nats-server 2.11, 2.12, 2.14 and
2.15, debug and release), 152 more over `ws://` and as many over `wss://`, the README's programs and the examples.

**0.1.0 does not build on kama 0.9.1392**, which came out on the day it was published: what a copy constructor copies from is read-only there (its
KR-677), and `Config`'s calls `fork` on the credentials and on the dialer, which was not a `const fn`. 0.2.0 builds on both. `ci` has
only the floor, so it was the tests on a newer kama by hand that showed it. Since 2026-12-30 a workflow of its own, `newest`, asks at
each push ([How it is tested](#how-it-is-tested)).

**The floor is 0.9.1392** since 2026-12-31. Built with an older one, a connection grows with every request it makes, as their `Map` does when entries
come and go: 500 publishes at a time to a stream took 135 MB after 8 s and 983 after 40, and 5 MB, steadily, with this one. So it is with all
versions up to 0.3.0, unless they are built with it, which 0.2.0 and 0.3.0 can be. It also has `kama test`, which can do without the copy of the
sources that `tools/test.sh` compiles; to move the unit tests is a change of its own.

## Next, in the order agreed on 2026-12-30

This package was held against the sources of the seven official clients that day (Go, Rust, JavaScript, Java, .NET, Python, C), by reading
and searching them, not by running them. All they have in common is here, WebSocket since 2026-12-31 (the C client has none). What it lacks beside that is a past:
[how fast it is](#how-fast-it-is) is known since 2026-12-31, and it has run [for a night](#a-long-run), which is not months of use.

| | what | notes |
|---|---|---|
| 1 | Windows | nothing here is known to stand in the way, and nothing has been tried |

**Before the next release, another long night**: `tools/soak.sh --hours 8`. The one there was ran the code from before publishing to a stream was
made faster, which changed how each request is made; that code has had half an hour of it, and what reads a stream has changed since. Best once kama's work on `const` is in (below), as that
changes the sources again.

**Known to be wrong, and small:** an object store whose stream mirrors another's without renaming opens and seems empty, as mirrored buckets
did: tried on 2.15.4, with an object of 2 messages in the mirror and none in `list`. One that renames (`$O.near.>` to `$O.far.>`) is read. No
ADR says what a mirrored store is; to refuse it with a word is the least.

**No more measuring until kama's work on `const` and its optimization are in a release** (the owner, 2026-12-31). Then fresh numbers beside both nats.go
and async-nats, and only those are to be shown to anybody. The work is kama's KR-532, `const` as a type argument, under way on the owner's Linux machine.
It is also to replace the second, read-only types, `ConstView` and `UnsafeConstPtr` among them, which are all over this code. So, when it is there:

1. Raise the floor, everywhere it is named, and have the sources follow. Keep a build of `bench/` from before.
2. In a quiet hour, `tools/bench.sh --rust --also <the build from before>`. The hour is quiet when nats.go comes out as in [the table](#how-fast-it-is).
3. New tables here, and the README's sentence on speed after them.

**One request at a time** is where async-nats is ahead ([the Rust client](#the-rust-client)), and it reads from a stream for half of the kernel's time
([where it goes](#where-the-time-goes-when-a-stream-is-read)). To follow it in either, whoever waits for an answer or a message would have to do the driver's
work meanwhile. That goes against the first decision below, so it is the owner's to decide.

Not planned: push consumers. nats.go still has them, but a pull consumer does what they do and is never sent more than it asked
for. One that exists is listed and reported (`ConsumerInfo.isPush`); it cannot be read. Nor fast ingest, the other half of ADR-50
(server 2.14): it is a protocol of its own. Nor, for now, [compression over WebSocket](#websocket).

## How fast it is

Measured on 2026-12-31 by `tools/bench.sh`: macOS arm64 with 12 cores, nats-server 2.15.4 on the same machine, kama 0.9.1392 with `--release`, and the
official `nats` CLI 0.5.2, whose `bench` is made with nats.go 1.56.0. 128 bytes, one connection, the two in turn, the middle of three rounds. In
messages a second, and in brackets the middle and the slowest in a hundred, of a message or of a batch of 500:

| | nats.go | @kama/nats | processor time and memory, nats.go | @kama/nats |
|---|---|---|---|---|
| publish | 9.24 million | 17.4 million | 0.42 s for 3 million, 74 MB | 0.11 s, 24 MB |
| receive | 4.29 million | 4.55 million | 1.27 s for 3 million, 34 MB | 0.68 s, 5 MB |
| request, one at a time | 19,005 (52 and 75 µs) | 19,590 (50 and 68 µs) | 0.49 s for 20,000, 31 MB | 0.23 s, 5 MB |
| publish to a stream, one at a time | 35,526 (27 and 43 µs) | 33,880 (29 and 42 µs) | 0.37 s for 20,000, 33 MB | 0.22 s, 5 MB |
| publish to a stream, 500 and wait for all | 444,937 (1.10 and 1.43 ms) | 467,746 (1.04 and 1.33 ms) | 0.38 s for 300,000, 35 MB | 0.23 s, 5 MB |
| the same, always 500 under way | `bench` has none | 531,640 | | 0.25 s, 12 MB |
| read from a stream, and acknowledge | 473,720 | 492,782 | 0.79 s for 300,000, 34 MB | 0.59 s, 5 MB |

- **Not to be taken at its word:** `bench` takes the time of each publish, which costs it most in the first line. In the second, the publisher and
  the server may be the limit, and not the one who receives.
- **Publishing to a stream was slower, and why.** With 500 under way it was 372,203 a second that morning. The acknowledgement was read about six
  times, being taken apart, written as JSON again and parsed for each field: reading it once made it 450,000. A request took the lock twice and woke
  the driver for nothing: with once, 469,000.
- **One at a time stays 5% slower, for less processor time.** Each call wakes three threads by way of the kernel, at about 1 µs each, where Go has
  threads that go on looking for work, and often runs the next goroutine on the same one. A driver that never sleeps shows that this is all of it:

  | 30,000 calls | a second | processor time |
  |---|---|---|
  | nats.go | 35,400 | 0.55 s |
  | as it is | 33,900 | 0.33 s |
  | the driver looks on for 8 µs after each answer | 34,700 | 0.42 s |
  | the driver never sleeps | 38,900 | 0.84 s |

  So it could be had for 2.5 times the processor time, to save 4 µs of a call that takes 30 here, and far more over a network. It is not done.

Measured once, not in the table's rounds. nats.go first, in messages a second:

| | publish | receive | publish to a stream, 500 | read from a stream |
|---|---|---|---|---|
| 16 bytes | 10.9 and 16.5 million | 5.24 and 5.43 million | 465,734 and 484,736 | 471,021 and 490,808 |
| 16 KiB | 457,609 and 871,978 | 306,943 and 338,386 | 137,614 and 144,173 | 201,540 and 234,643 |
| 1 MB, 20 for 500 | 6,966 and 6,936 | 5,803 and 7,605 | 4,299 and 3,923 | 6,082 and 6,588 |
| 128 bytes over TLS | 7.14 and 11.4 million | 2.35 and 2.35 million | 414,851 and 412,909 | 447,551 and 458,288 |

- *Slower than nats.go, and not looked into:* publishing to a stream one at a time over TLS, 35,461 and 31,391 (11%); messages of 1 MB to a stream (9%);
  and eight isolates that publish at once over one connection, 14.7 and 6.7 million, for they wait for the one lock. There `bench` has
  eight connections. The same eight make 77,445 and 97,435 requests, and 96,659 and 120,500 publishes to a stream, one at a time each.
- *Keys*: 33,524 and 32,294 puts, 36,842 and 35,878 gets. *Objects* of 10 MB, ours only: 37 puts and 41 gets a second, with 16 and 32 MB of memory.
- *Not measured:* Linux, and a server that is not on the same machine.

### The Rust client

`tools/bench.sh --rust` has async-nats 0.53.0 take its turn, by `bench/rust`, with all that the compiler can do (Rust 1.101, `lto = "fat"`). It was run three
times on 2026-12-31, **while the machine had other work**: nats.go came out up to a fifth below the table above. So these are no numbers to be passed
on, only what was the same each time, all in turn:

- *A request, and a publish to a stream, one at a time: async-nats is ahead*, of this package and of nats.go, by 9 to 20%, and for less processor time
  (0.17 to 0.23 s for 20,000 requests, and 0.23 to 0.28 here). Its connection and its caller take turns on one thread, where here each call
  goes to another thread and back. That is the time which a driver that never sleeps saves too.
- *A plain publish: this package is ahead*, with 14 to 17 million a second, and 8 to 12.
- *Publishing to a stream 500 at a time, and receiving: no difference* that three rounds could show.
- *Reading from a stream: about the same rate, for little more than half the processor time* (0.34 to 0.45 s, and 0.60 to 0.79 here). It was looked
  into the day after ([Where the time goes](#where-the-time-goes-when-a-stream-is-read)).
- Both take 5 to 13 MB of memory, but for a plain publish, where this package's buffer grows to 25.

On one thread (`async-nats1`) it is as fast as with a thread for each core, but for the plain publish.

### Where the time goes when a stream is read

Looked into on 2027-01-01, by samples of both programs while they read 2 million messages of 128 bytes and acknowledged each. In nanoseconds of
processor time a message, for comparison among themselves only, as the machine had other work:

| | async-nats | @kama/nats before | now |
|---|---|---|---|
| its own code | 630 | 930 | 700 |
| the kernel | 670 | 1,300 | 1,300 |

- **Its own code did things twice.** The acknowledgement subject was copied twice, walked six times for its numbers and once more when it was published to;
  the subjects were checked to be UTF-8 though they are ASCII; the line feed was looked for byte by byte; and the clock was read twice for every
  message, also for one that was there already. Each is done once now, or only when it is needed. A whole run takes a tenth less processor time,
  at the same rate; publishing and requests are as they were.
- **What is left is the kernel's, and it is the two threads.** Reading and writing the socket costs what it costs async-nats. The rest is the driver waking
  the reader and the reader the driver, 444,000 switches in all, and 213,000 there.
- *Tried, and no better*: acknowledgements that wait for the reader to run out of messages before they wake the driver (no fewer switches; or, when they wait
  for as long as 1 ms, 6% less of the kernel's time and acknowledgements that are late by as much); a reader that is woken once, at the end of what one read of
  the socket brought; and a channel of kama's that wakes after it has let go of its lock.

## A long run

In the night to 2026-12-31 `tools/soak.sh` ran for 8 hours: one program and three servers (2.15.4, streams with three replicas), with everything at
once, and a server killed, frozen or told to leave, or another connection asked for, every 5 minutes. **Nothing was wrong**, in 92 troubles and 147
reconnects:

- 7,388,271 messages were stored and all of them read, 14 a second time; 518,879 keys were put and the watcher ended with what the bucket had; 13,592
  objects had their digests; 1,141,135 requests, the slowest 1.8 s. 1,005 calls failed while a server was away, each within its time.
- Memory was 12.2 MB in the second hour and 12.8 in the last, open files 12 and threads 16 throughout. It rose in steps and then stood for an hour and
  a half with more than 20 reconnects in it, so what rose is not what a reconnect leaves behind.
- What is counted as wrong is at the top of `tests/integration/src/soak_test.kama`. That it finds such faults was seen in copies: a waiter that
  is never removed, frames that are sent again after a loss, and a core message that is dropped.

The same day, with the faster code, for half an hour and with a trouble every 2 minutes: nothing wrong in 14 troubles and 24 reconnects, with 463,149
messages stored, all of them read, 1 a second time. Memory was 11.2 MB after 5 minutes and 11.8 at the end. That is too short to show a slow leak.

And as long over `wss://`: nothing wrong in 14 troubles and 26 reconnects, with 459,579 messages stored and each read once. Memory was 11.5 MB and then 12.1.

## Decisions

nats.go v1.56.0 is the model; the ADRs of nats-io/nats-architecture-and-design, the authority. Each entry says what differs.

### The connection

- **One isolate owns the socket; everyone else appends to a buffer.** A publisher writes its whole frame under the one lock
  and goes on; the driver takes everything that is there and writes it at once. The lock is never held over a network wait.
- **A request takes the lock once**: its waiter, its subject and its frame go in together, or none of them does. So there is no request that waits for
  an answer and was not published (a `reconnect` waited in vain for one, 3 of 120 times), and the driver is woken only by the first who writes. Waiters are kept by the number in the token, which stays
  random: whoever answers one request must not be able to guess another's.
- **After a read that was not full the socket is not read again**, as the poller tells of what comes later. Not over TLS, where every record is such
  a read.
- **The driver sleeps when there is nothing to do.** To look on for a while would be faster on one machine only ([How fast it is](#how-fast-it-is)).
- **Nothing handed to the operating system is sent twice.** After a reconnect only messages of which no byte was written go
  out. nats.go does the same with its pending buffer.
- **Who closes has the server stop first, and waits for its word.** The driver writes what was published, UNSUB for every subscription
  but the inbox of the requests, and PING, and reads on until the PONG, for 2 s at most. A socket that is closed with bytes unread is reset, and the
  server drops what it had not read: with 6 MB coming in, up to 1,677 of 2,000 messages never arrived. A member of a queue group took up to
  2,578 of 14,000 along. And the server counts what it writes to a socket that is gone as delivered: of 200,000 messages to ten JetStream readers that
  went away in the middle, 109 to 265 had not come again after 8 s, as they waited for the ack wait; now none do. None of the official clients was seen to do as much:
  Go writes what it has and closes, Java can be told to flush first.
- **Another connection when asked** (`Client.reconnect`), the choices that differ among the seven clients:
  - *It returns at once*, as in all but Java, which waits for the new server; here a `flush` after it does. It is refused with
    `setReconnect(false)`: in JavaScript the connection then ends for good, and in Python nothing happens, without a word.
  - *The server is left as by `close`*, and what is published after the call goes to the next. Go writes what it has and closes. As no caller waits,
    a slow link has more time: 2 s without anything moving, and 10 s in all. What was not written by then goes to the next server.
  - *Requests go on waiting*; Go fails them all. The PONG says that a publish arrived, not that its stream has acknowledged it: in a trial with 1,000
    publishes under way, 26,351 of 34,846 had no acknowledgement yet. Most came over the next connection, which on loopback is there in a
    millisecond, but on two of the four servers so many never did that the trial had no end. So the server has 250 ms after the PONG, and as long
    again after each answer: then all came, and 17 ms was the longest silence among 60,053, with one replica or three. It is not longer, as no
    subscription receives anything meanwhile, and one request that takes long would have each reconnect take as much.
  - *Publishers wait for room meanwhile*, as when there is a server, until a first round finds none.
  - *While there is no server it ends the wait between two rounds*, as in Go, but never one shorter than the first, and the next is as long as
    it would have been. So a program that calls it at each `ConnectFailed` does not have it try without a pause.
- **Other servers** (`Client.setServers`; Go, Rust and Python have it) count from the next connect on, and those before are forgotten, whoever told of them.
  - *The list waits in `Core` until then*, so what the present server says of its cluster is not added to it. In Go it is, unless discovery is off.
  - *One that comes during an attempt counts for that one too*: a server that is not in it is let go before anybody hears of it.
  - *All of them are tried in the round that is under way*, but only once does it begin anew: a program that names some at each failure had
    16,860 attempts in 2 s.
  - *A server that was reached over TLS, or was to be, stays so* for as long as the connection lives, when it is named again as `nats://` and though
    others were named between, or the login would go out in the clear. So it does without being named again; before, only the servers it told of
    did. nats.go does not remember it of a server that is named with `nats://`.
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
- **A request with many answers is a subscription that is read** (ADR-47; nats.go has none, orbit.go has). The ADR's sentinel needs
  nothing here: the caller sees each answer, and drops `Answers` when one was the last. What came in time is handed out however late it
  is asked for, and then it unsubscribes, so that whoever answers without end cannot keep it going. When the connection was lost
  meanwhile, the end is `Disconnected`: some may have been missed.
- **Header names are case-sensitive**, as in nats.go and unlike HTTP.
- **Post-quantum nkeys are refused** by name: `@kama/sodium` has no such signature yet.

### WebSocket

RFC 6455 is the authority. What the servers do was seen on 2.11.17, 2.12.15, 2.14.11 and 2.15.4, which are alike in it, and read in their source; six of
the official clients have it, and were read.

- **It is one more `Transport` over a `Transport`**, as TLS is, in `src/websocket/`. What is above takes bytes, wherever they are cut; the driver knows
  nothing of it.
- **A frame is written whole before the next is taken**: 64 KiB at most, copied, as it has to be masked. `write` tries the socket once for what it took. When
  that fails it says so at the next call, not at this one: an error after a part went out would have the rest of the connection's code
  send that part again.
- **What INFO says of TLS is not looked at here.** It is what the server's port for NATS wants, and comes over WebSocket too. TLS is there before the
  first word, or not at all.
- **A server that is told of gets the kind, the path and the headers of the one that told of it.** INFO names the cluster's ports for WebSocket, without a
  scheme. Without the path a cluster behind a proxy is lost at the first reconnect; in Go it has to be said again (`ProxyPath`).
- **A list with servers of both kinds is refused** (the owner), as in Go, Rust and Python: each server tells only of ports of its own kind, so what is known of
  a cluster would change with every connection. `setServers` may go from one kind to the other, since what was known is forgotten then.
- **HTTP headers are fixed, or asked for at each connect** (the owner): Go, Java and .NET have both. What the request needs itself cannot be set, nor can
  `Nats-No-Masking`: the server would then take our masked frames as they are. A `User-Agent` is sent, as some gateways refuse who has none.
- **`setTls` with `ws://` means TLS**, as with `nats://`, and as in Go and Python. Rust and .NET refuse it.
- **No path, no query and no header's value is in an error**, nor is anything a proxy answers but its number: it likes to repeat the path.
- **Not compressed** (the owner): off unless asked for in every client that has it. It costs both sides processor time, and it is where the server is
  strict: a compressed message may be 8 times `max_payload` at most. One that is not may be of any size, so 64 KiB is right for a small `max_payload` too.
- **Masked, always**, though the server would do without for who asks. No official client asks, and a proxy may not take it. The loop that
  puts the mask over what is sent goes by raw pointers, as the C compiler then has it do many bytes at once.
- **A PONG goes between two frames**, and only the last PING has one (RFC 6455, 5.5.3), so a server that sends them without end fills nothing.
- **What a server sent before its CLOSE is read first**, as `-ERR` says more than the 1008 or 1009 after it. A CLOSE of 1000 or 1001 is the end of the stream,
  like any other; one of another code is the error.
- **`Connection` in the answer may have several words**, as a proxy may send them; Go wants exactly one.
- **`nats://` to a port for WebSocket times out**, and nothing better can be said: such a server waits to be spoken to for as long as one likes.

### JetStream

- **A publish that finds nobody there is tried 3 times, 250 ms apart**, as in nats.go. `startPublish` is not tried again (nats.go's
  is): its `wait` says `NoResponders`, and the caller has the message. A timeout is never tried again by
  itself: the message may be stored, and only the caller knows whether it has an id.
- **An acknowledgement as servers write it is read in one go**: the four fields that are known, each once, in plain characters. Whatever else comes,
  an error among them, is parsed as any JSON, with all its checks; a table in `tests/unit/stream_test.kama` holds the two against each other.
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
  value would else be read as another's, at another revision, and a forwarded message's old `Nats-Pin-Id` taken for its reader's own. The publisher's stay in `headers()`, as `getMessage` has them.
- **Stored messages are read many at a time in pages** (ADR-31; nats.go has no such call, and orbit.go's does not page) of 1,000
  messages or 8 MiB. The size is always said: there is no flow control, and the server's own limit is 64 MiB, all that a subscription
  holds. What four servers were seen to do, 2.11 to 2.15, decides the rest:
  - *`Nats-Num-Pending` of 0 does not end it.* When a limit has cut the last messages of subjects short, 2.11 says one too few, so 0 with
    one left. The end is a page that no limit cut short.
  - *The next page is not held to the first one's place in the stream*, though that (`up_to_seq`) is how the ADR pages. A subject
    written between two pages has no message left before that place when the stream keeps one of each, and would be in neither page.
    Without it such a subject may come twice, the later message last.
  - *A page from a replica that is behind the first one is asked for again*, as it may lack subjects. What it did give is kept.
  - *`Nats-Last-Sequence` must be the message before.* If it is not, one was dropped on the way, and it asks again from there. It does
    the same after a reconnect.
  - *More than 1,024 subjects are an error* (413), whatever the page's size: the server counts all that match.
- **Such a request goes to `DIRECT.GET.<stream>`**, as the protocol has it. A user who may only use `DIRECT.GET.<stream>.<subject>` can
  read single messages, and gets no answer to this.
- **A batch is gathered first, and sent whole when it is published** (ADR-50; nats.go has the stream's setting and no publisher,
  orbit.go sends each message as it is added). One that was begun holds one of the 50 places a stream has for them, and 2.12 ends
  it 10 s after its beginning, whatever comes meanwhile: here that time does not run while the caller thinks. What is wrong with a
  message is found before any is sent, a batch that is dropped has cost the server nothing, and one that failed can be published
  again as it is.
- **The stream is asked first whether it takes the batch**, once for each. nats-server 2.11 knows nothing of batches, and stores
  every message of one by itself without an error; waiting for the first answer, as orbit.go does, is too late, for that message
  is stored by then. So a message is sent that no server stores: it has the batch's id, expects the stream `-`, and is in the
  middle of a batch that nobody began. 10060 is a server that is too old, 10174 a stream that takes no batches, and 10176 (or
  10175) is yes. Its sequence is the batch's length, and 10199 says that this is too long: how many a server takes is a setting of
  its own, 1,000 unless it is changed, so nothing here knows it.
- **Every message of a batch asks for an answer**, for 10176, all that the last one gets, says that nothing was stored and not
  why. The cause is told only to the message that it is about: so the first one refused is the error. After a 10176 it is waited
  for, up to 1 s, as another stream's answer may come later than the refusal it is the cause of. 500 messages or 8 MiB are without
  an answer at most.
- **A batch without an answer is not published again by itself**, like a single message. Its id is no help: asked again, the
  server says 10176 whether it was stored or not. The caller can publish it again when every message has an id, and `isDuplicate`
  (10201) says that one of them is there already. That stays an error, for it may have been another batch's.
- **What else four servers were seen to do with batches**, 2.12 to 2.15, 2.11 having none:
  - A batch belongs to the stream and not to the connection: begun on one, it was ended on another.
  - From 2.14 on it lives 10 s from its last message. The 51st at once is refused with 10210, on 2.12 with 10176.
  - What messages expect is held against the stream as it was before the batch, and when one is wrong all are refused (10071). A
    subject's last sequence may be expected by any message but one whose subject was written earlier in the batch (10164), the
    stream's by the first alone, the last message's id by none (10177). What can be seen beforehand is refused here, by the name
    of the message.
  - `Nats-Batch-Commit: eob` ends a batch without a message of its own from 2.14 on; 2.12 answers 10200, so it is not used.
  - *In a cluster of three, whose leader was killed or frozen again and again under four writers*, each batch was there whole or
    not at all, some 26,000 of them; every one that was acknowledged was there, and none that was refused.
- **A reader says its group and its turn with the options of the read** (ADR-42; nats.go, nats.js, nats.java, nats.net and nats.rs have it
  so, too): they are a request's own in the protocol, for the readers of one consumer differ in them. `Turn` is one of three, so that no
  reader can ask by two policies. `messagesWith` asks for the consumer first, and says what does not fit; a fetch leaves that to the
  server's 400, as it would cost each a round trip.
- **A pinned reader reads with `messages`, not in batches**, as in nats.java and nats.rs. A pin lasts only while requests come, which
  separate fetches cannot see to. So the id is a `Messages`' own, and there is none to share.
- **A pinned reader asks each time a third of its pin's time has passed, with however much on hand.** The other clients were not seen to:
  500 messages at one a second would lose the pin half way, and the next reader begin beside this one. Its requests live no longer than
  that either. At less than 3 s it asks each second.
- **A 423 ends the id and all that was counted on, and the next request goes out at once.** Each open request gets one. The second finds no
  id and is passed over: old requests are before new ones in the server's queue, so it is never about the new one. Then the pin's
  time is asked for again, as that is what may be changed while readers read, and the request that is already out counts by the new one.
- **`isPinned` goes by the time as well as by the id**, since nobody is told of a pin that ran out before there is a message for somebody else. After
  a pause that was too long, only a message that came later than those on hand proves that the pin is still there.
- **`stop` does not unpin.** `CONSUMER.UNPIN` ends the pin of whoever has it, and what is on hand is still to be done. The caller knows when.
- **What four servers were seen to do with groups**, 2.11 to 2.15:
  - *A reader that is gone can be pinned.* Its request stays until its time is over, and the server pins before it looks whether anybody
    listens. If nobody else waits, the next reader has nothing until the pin runs out, 2 minutes; `unpinConsumer` ends it. (2026-12-29, by
    a program of its own; worth a report to nats-server.)
  - *On 2.11 an unpin wakes nobody*: what waits already is given at the next request, or with the next message.
  - Any request with the id keeps the pin, one with `no_wait` that finds nothing included. Messages and acknowledgements do not, nor
    a request that is still open. The first message pins, and the id is in it.
  - The pin does not outlive the consumer's leader: 409, and then a 423 for the old id. A 423 says what was left of its request, but not on 2.11.
  - Of an overflow's two conditions either is enough; 2.11 wants both. The ADR's `failover` is in no server. `prioritized` is from 2.12 on:
    2.11 calls it invalid JSON (10025).
  - A request without the group, or with another, is a 400; so is one with what belongs to another policy, but 2.11 serves it all the same.
    A consumer without groups takes no notice of a group.
  - A group's name has 16 characters at most (10162). Two groups are accepted, but have one pin between them, so only one can be set
    here. A push consumer can have none (10178). Group and policy can be changed later, though the ADR says not.
- **A consumer is asked for before it is reset** (ADR-60). An older server does not answer a reset, nor does any when the consumer or the stream is
  not there, so all three would be a timeout of 5 s; the seven clients leave it at that. The report has the API level of the server that leads this
  consumer (`_nats.level` in its metadata: 1, 3, 4 and 5 on the four), where `$JS.API.INFO` would have the meta leader's. A timeout then means that
  it may have been done.
- **What 2.14 and 2.15 were seen to do with resets**, the same in everything:
  - Without a number a consumer begins after the last acknowledged, and what comes again counts as delivered for the first time, also with
    `max_deliver` 1. A number goes there, forward or back, if the consumer delivers all or from a start; else, and before that start, it is 10204.
  - A number past the end is taken, and all that comes before it is skipped; a reset without one does not bring it back.
  - With interest retention what is skipped is deleted, once every consumer is past it. In a work queue it stays, and nobody gets it until a reset
    back.
  - A late `ack` of what was delivered before settles the message if it was delivered again since. If not it counts for nothing, `ackSync` is a
    timeout, and the message comes again.
  - `Messages` goes on from the new place. `OrderedMessages` whose consumer somebody else resets misses nothing and has nothing twice.
  - With three replicas it is still there when the consumer's leader dies right after.
  - What is pending may be one short in a cluster, and stay so: a consumer whose server was a message behind when it was made counts from there. The
    place is right all the same.
- **A schedule is a call of its own, and the stream is asked first** (ADR-51). In six of the seven clients it is options of a publish, and orbit.net
  and orbit.java have more; none asks. But 2.11 keeps a schedule as any other message and never sends anything, and drops the stream's setting as
  quietly; 2.12 ignores a source and a rollup, and sends the schedule's own text.
  - *The question* is a schedule that none takes: `@every 1s` without a target, which also expects the last message to have an id that none has.
    10070 is a server without schedules, 10188 a stream without the setting, 10189 a server that has only `@at` (2.12), and 10190 one that has all.
    The answers are the same with three replicas. The question for batches (`Nats-Expected-Stream`) does not work here: the schedule is looked at
    first.
  - *`startSchedule` does not ask*, as it is for many at once over a slow link, where twice the round trips would count.
  - *What is wrong with one is said here*, as a server says little: five fields of a cron expression, which is how most write them, are "pattern is
    invalid". An interval with a part of a second is refused, since the server rounds it; so is one that ends itself, which 2.12 takes and later
    ones refuse (10212).
  - *A time keeps its milliseconds*, as the server does. nats.go and orbit.net cut it to the second, and so send early.
- **To end a schedule with a publish takes its sequence.** Without it a schedule that is gone is ended without an error. With it that is 10071, also
  in a batch.
- **What the servers were seen to do with schedules**, 2.12 to 2.15:
  - **Ended as it is sent, a schedule may do both**, though the ADR says that the expected sequence rules that out: of 1,200 that were ended within
    4 ms of their time, both happened to 105 on 2.12, 204 on 2.14 and 1 on 2.15; with three replicas, to 100, 230 and 328 of 800. A script without
    any client saw the same: 379, 93 and 259 of 2,400, and 1,284 of 2,000 with three replicas on 2.15.4. Never neither, and never sent twice. The
    server has made the message when the end arrives, and stores both. Nothing here can prevent it. (2026-12-30 and 31. Nobody had reported it to
    nats-server; a report is written, and the owner decides whether it is sent.)
  - *A leader that dies or freezes before the time, or as they are sent, loses none and doubles none*: 600 on each version. The next leader sends
    them once it is chosen, some seconds late.
  - *A server that was down* sends what it missed within half a second of its return: for a schedule that repeats one message, however many there would
    have been, and the next at its usual time. **But one that was killed before such a schedule had sent anything forgets that it was due**: `@every`
    begins anew at the return, and cron waits for its next time, which may be next year. After a stop in good order it does not. (2026-12-30, 2.14.11
    and 2.15.4, every 10 s, and once a minute by cron.)
  - *With interest retention a schedule nobody reads is acknowledged and not kept*. `max_age` removes one before its time, unless it has a
    `Nats-TTL` of `never`.
  - *Another message on a schedule's subject* stops it from 2.14 on. On 2.12 it is not sent either, until the server is started again: then it is.
  - *What a schedule sends is stored, not published*: a subscription has nothing, a consumer does. It has the schedule's own headers, but not its id
    or what it expected.
  - *A schedule and the end of one may be in a batch.* There is no call for the first: `PublishBatch.addWith` with the headers does it, and asks
    nothing.
  - A schedule on the same subject with the same `Nats-Msg-Id` is a duplicate, and the first is sent. The setting is refused beside `Discard.New`,
    and cannot be turned off again (10052 for both).
- **Configurations keep what they do not know.** A stream's configuration read from a newer server and written back loses
  nothing, and `setField` reaches a setting this client has no name for.

### Key-value buckets

- **Reads go to any replica**, as every client's do. `setReadFromLeader` is for reading one's own writes.
- **`get` answers `None` for a key that was never there and for one that is deleted.** `history` tells them apart.
- **A `put` that timed out may be stored later, over a newer value**: seen when a frozen server woke and went on with what it had. No client can
  prevent it, as it is the server's to take; `update` at a revision does, and the README says so.
- **`getMany` asks for the last message of up to 1,024 keys a request**, and no more than a quarter of the server's largest message. It
  answers for each key asked, in that order, so a key that has no value is seen.
- **After `setReadFromLeader`, `getMany` asks for each key by itself**, 64 at a time, for only single messages can be had from the
  leader. Whoever set it wants to read their own writes, and a replica that is behind would quietly not give them.
- **`commit` changes a key once.** Changed twice, the second change could not expect a revision: the first has none before it is
  stored.
- **A `create` in a commit goes over a deleted key**, as it does alone. It expects that there is nothing; when that is refused,
  the keys that are to be made are looked at once, and if only deletions are in the way, all is sent once more, expecting those. A
  value in the way is the conflict it was.
- **The revisions a commit answers come from its acknowledgement**: the messages of a batch follow one another in the stream, so
  the last one's place gives the others.
- **`entries` reads through an ordered consumer**, as `keys` does, not in batches: a pattern may match more than 1,024 keys, and nobody
  can know before.
- **A mirror is read by the subjects of the bucket it mirrors, and written there** (ADR-57 says how one is made, not how it is
  read). nats.go writes there too, but in the same domain looks for the keys under the mirror's own name, where there are none: the `nats` CLI
  0.5.2 does not find a key in the mirror it made itself, and this package does. A mirror that renames all its keys to its own name
  (`$KV.first.>` to `$KV.near.>`) is read here too, as somebody may have made one for such a client. No other renaming is taken in a mirror:
  a put would come back as another key, or not at all.
- **A mirror of some keys is refused beside the bucket it mirrors, and so is one that renames.** With `mirror_direct` a mirror answers
  direct requests for the other bucket, and says of a key it has not got that there is none. On all four servers, with 20 keys in the
  mirror and 20 not, about a quarter of the plain `get`s of the *first* bucket found nothing, and half of them when the mirror renamed: for good,
  for every client, and without an error. The server turns `mirror_direct` on by itself when it sees that the other allows direct requests, and
  `false` does not help. `addSource` gives the same keys and harms nobody.
- **A mirror of another domain's bucket has `mirror_direct` off**, against ADR-57, which has it on always. Nobody asks it from the other domain,
  but in its own it answers for a bucket of the other's name, if there is one: about half the `get`s of that had the other domain's
  values. Off, the server leaves it off, and all was right. So there a mirror may have a filter. nats.go sets it, so to the server a mirror over
  domains made by one client differs from the other's.
- **What a mirror holds is seen from its first message**, one more request to the mirror and none to the bucket it mirrors, as it
  must open while that is out of reach. Only when the message is not of that bucket is the bucket asked: it may be a mirror itself, and the
  keys, and the puts, are then the first one's. An empty mirror asks too, and opens without an answer; a user who may not ask there waits
  the call's timeout for that.
- **After `setReadFromLeader` a mirror asks the leader of the bucket it mirrors.** The mirror's own leader may be behind, and would not
  keep the promise. `keys`, `entries`, `history` and watches read the mirror always.
- **`create` over a deleted key looks at the leader**, and for a mirror at the other bucket's. nats.go asks whoever answers direct requests,
  and in a trial some 150 to 170 of 200 such requests for a mirrored bucket were answered by its mirrors: one that is behind has the value yet,
  and a key that is free would seem taken.
- **How far a mirror is behind**, on loopback, 2.11.17 and 2.15.4: 0.3 to 0.8 ms after a put, 3 ms at the most of 360. Enough for a `get` right after a
  `put` to miss it.
- **A source's filter becomes its renaming**, since the server refuses both together (10144), each * as `{{wildcard(n)}}`, for it refuses a
  * in the new name too (10146). nats.go sends both. A source of the same name in another domain renames nothing, as in nats.go. A filter may be
  a pattern of keys, or of subjects: no key begins with a dollar.
- **`names` lists every stream `KV_…`**, as nats.go does on its main branch, later than v1.56.0: a mirror has no subjects to be found by.
- **What four servers were seen to do with mirrors**, 2.11 to 2.15, the same but where it says so:
  - A mirror has the sequences of the other, with a filter too. A key's purge is followed, being a message; a purge of the stream is not, so
    `purgeDeleted` cleans the mirror alone. What is purged from the mirror stays away, and the mirror goes on.
  - It may not have subjects (10034), sources (10031), a marker TTL (10052) or `allow_atomic` (10198; 2.11 takes that without a word, so it
    is refused here). It may have `allow_msg_ttl`, and needs it to let markers go.
  - A value that goes by age comes to mirrors and sources as the marker the bucket leaves. If it leaves none, they keep the value.
  - What it mirrors cannot be changed (10055). From 2.12 on it can stop mirroring and take subjects of its own; that is for `updateStream`.
  - A mirror of a stream that is not there is made, and says so in its report (`SourceInfo.error`).
  - Not only for mirrors: in a bucket with a history and markers, a TTL shorter than the markers' is raised to theirs.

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
- **An object that is read whole gets its room at once**, by the size in its metadata, but for no more than 64 MiB before the bytes are there, as
  that size is only what somebody wrote. Growing step by step, a program that read a hundred objects of 10 MB came to 648 MB, for macOS keeps large
  blocks that were outgrown; now it stays at 30.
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
- `tools/test-integration.sh`: 22 groups against four server versions, debug and release. They kill and restart servers under load, close
  connections and ask for others while messages pour in, freeze one so that only the connection is lost, stop a stream's leader twice in a cluster
  of three, kill and freeze it under those who publish batches and then read back what was kept, kill it just before a hundred schedules are due,
  and let credentials expire and be renewed. One of them, `soak`, is a short form of the next.
  With `--over ws` or `--over wss` the same tests reach their servers over WebSocket, but for the three groups that are about ports; `websocket` has what
  is its own: each wrong port, a login in a cookie, from TCP to WebSocket and back, and a proxy that wants a path, and a new token at every connect.
- `tools/soak.sh --hours 8`, begun by hand and at night: [A long run](#a-long-run). It stops by itself when something is wrong, when nothing moves, or when
  memory or the disk runs short.
- `tools/bench.sh`, by hand: [How fast it is](#how-fast-it-is). Its programs are `bench/` and `bench/rust`, projects of their own that are not published. CI has no limits
  for it: its machines are too uneven, and a red build that means nothing is soon ignored.
- Once, by hand, on 2026-12-28: objects exchanged with the official `nats` CLI 0.5.2 in both directions, with links and
  metadata, and the streams' configurations compared. They are the same.
- Once, by hand, on 2026-12-30, with the same CLI on 2.15.4: buckets that mirror and source one another, made by either client and used by the
  other. The server takes the configurations of the two for the same.
- Once, by hand, on 2026-12-29, with the same CLI: `nats micro list`, `ping`, `info`, `request` and `stats` against a service of this
  package, and `Discovery` against the CLI's own demo service.
- Once, by hand, on 2026-12-31: `wss://` through Apache 2.4.67, which ended the TLS, wanted a path and a token, and passed the rest on to a server's port for
  WebSocket; a wrong token, a wrong path and none were each refused in the right words. And through a forwarder that hangs up after 3 silent seconds: with
  `setPing` at 1 s the connection lived, and without it was lost and made again.
- `tools/check-readme.sh` and `tools/check-examples.sh`: every program a reader may copy.
- **`ci` pins the compiler and the dependencies; `newest` has the newest of both**, as somebody who starts today gets them. `ci` is red
  only by a commit, and `newest` by what others release. It runs `tools/test.sh`, on a push and by hand, for `main` and for the last
  release's tag:
  - *The tag too*, since it was what is published that broke. A job for `main` alone is green again as soon as `main` is mended,
    while what people install still does not build. `last release` red and `main` green means that a version is due.
  - *Not by the clock*, which the owner does not want: a new kama is seen at the next push, or when somebody starts it.
  - *A workflow of its own, and its failure is red.* A job that may fail without consequence is soon not looked at, and `ci` is green beside it.
  - *Linux only, and no live tests*: it is a question to the compiler, and `kama check` alone would have answered it for 0.1.0.
  - Tried on macOS before it was a job, with its own steps and 0.9.1392: `v0.1.0` fails with its two errors, `v0.2.0` and `main` pass.
