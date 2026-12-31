# @kama/nats

The [NATS](https://nats.io) client for [kama](https://kama-lang.org): publish, subscribe, request and reply, queue
groups, JetStream streams and consumers, key-value buckets, object stores, and services. It speaks the NATS protocol directly, in
kama, over `std::net`, so there is no C client to install. TLS comes from [`@kama/tls`](https://github.com/cosmic-canopy/kama-tls)
and nkey signatures from [`@kama/sodium`](https://github.com/cosmic-canopy/kama-sodium).

> **Status: 0.3.0.** Tested live on nats-server 2.11, 2.12, 2.14 and 2.15, alone and as a cluster of three, on macOS and
> Linux; Windows has not been tried yet. What comes next is in the
> [roadmap](https://github.com/cosmic-canopy/kama-nats/blob/main/docs/ROADMAP.md). In 0.x, a minor version may break the
> API. Needs **kama ≥ 0.9.1392**.

In most things it is as fast as nats.go or faster, for less processor time and memory, as measured on macOS: here are
[the numbers, and where it is slower](https://github.com/cosmic-canopy/kama-nats/blob/main/docs/ROADMAP.md#how-fast-it-is).

```json
"dependencies": { "@kama/nats": { "version": "^0.3.0" } }
```

## A first program

```kama
import { core::println, std::time::Duration, nats::Connection, nats::Client, nats::Subscription, nats::Message, nats::NatsError };

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Client client = conn.client();

    // `*` stands for one token of a subject, and a `>` at the end for all that follow.
    Result<Subscription, NatsError> subscribed = client.subscribe(subject: "greet.*");
    Subscription sub = match (give subscribed) { case Ok(value: s): give s; case Err(error: e): { return Result::Err(error: give e); } };

    Result<Unit, NatsError> sent = client.publishText(subject: "greet.joe", text: "hello");
    match (give sent) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };

    // `None` when nothing comes in time. Without a timeout, `next` waits until the subscription ends.
    Result<Optional<Message>, NatsError> got = sub.next(timeout: Optional::Some(value: Duration.fromSecs(s: 2i64)));
    Optional<Message> came = match (give got) { case Ok(value: m): give m; case Err(error: e): { return Result::Err(error: give e); } };
    match (came) {
        case Some(value: m): {
            string subject = copy m.subject();
            string text = match (m.text()) { case Ok(value: t): give t; case Err(error: e): "(not text)"; };
            println(s: "${subject}: ${text}");
        }
        case None: { return Result::Err(error: NatsError::Timeout); }
    };
    return Result::Ok(value: Unit::Unit);
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **`Connection` owns the connection; `Client` uses it.** An application needs one connection. `conn.client()` makes a
  client, `copy client` makes another, and each isolate takes its own. They all share the one connection, which an
  isolate of its own keeps: it reads, writes, answers the server's pings, and finds another server when one goes.
- **Publishing does not wait.** What is published goes out with whatever else is waiting, in order. Core NATS delivers
  at most once and says nothing about a message nobody received. `client.flush(timeout:)` waits until the server has
  everything. To have messages kept and acknowledged, use [JetStream](#jetstream).
- **A subscription is a queue you read.** There are no callbacks. `next` waits, `tryNext` does not, and `wakeOnMessage`
  wakes a `Poller` that waits for other things too.
- **Data is bytes.** `publish` takes a `ConstView<uint8>` and `message.data()` gives one. `publishText` and `text()` are
  for UTF-8. Headers go with `publishWith`, and come back with `message.header(name:)`; their names are case-sensitive.

## Requests and queue groups

```text
client.requestText(subject: "greeter", text: "joe", timeout: Duration.fromSecs(s: 2i64))     one answer, or an error
client.startRequest(subject: …, headers: …, data: …)                                         ask now, `wait` later
client.requestMany(subject: …, data: …, timeout: …)                                          every answer that comes in time
client.respondText(to: message, text: "hello")                                               answer one
client.queueSubscribe(subject: "greeter", queue: "greeters")                                 share the work
```

A request that nobody listens for fails at once, with `NoResponders`, rather than after its timeout. All of a
connection's requests share one subscription, so asking many at once is cheap. Each message to a queue group goes to one of
its members, wherever they run.

`requestMany` gives `Answers`, whose `next()` waits for one answer after the other and says `None` when there are no more. Use it
when several subscribers answer, or when one sends its answer in parts. With `requestManyWith`, `ManyOptions` can also end it after a
silence (`setQuiet`) or after a number of answers (`setMost`). When you have seen enough, drop it.

[examples/request_reply](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/request_reply/src/main.kama) has a service and its client.

## Ending without losing anything

`conn.drain(timeout:)` ends every subscription, waits until what has already come is read, sends what was published
meanwhile, and closes. A reader learns of the end as the error `Ended`.

```kama
import { core::println, std::concurrent::Isolate, std::time::Duration, nats::Connection, nats::Client, nats::Subscription, nats::Message, nats::NatsError };

fn void work(Client client, Subscription jobs) {
    while (true) {
        Result<Optional<Message>, NatsError> got = jobs.next(timeout: Optional::None);
        Optional<Message> came = match (give got) { case Ok(value: m): give m; case Err(error: e): Optional::None; };
        Message job = match (give came) { case Some(value: m): give m; case None: { return; } };
        _ = client.publish(subject: "done", data: job.data());
    }
}

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Client client = conn.client();
    Result<Subscription, NatsError> subscribed = client.queueSubscribe(subject: "jobs", queue: "workers");
    Subscription jobs = match (give subscribed) { case Ok(value: s): give s; case Err(error: e): { return Result::Err(error: give e); } };
    Isolate worker = spawn work(client: copy client, jobs: give jobs);

    Result<Unit, NatsError> sent = client.publishText(subject: "jobs", text: "1");
    match (give sent) { case Ok(value: u): { } case Err(error: e): { conn.close(); return Result::Err(error: give e); } };

    // Before `worker` is dropped: see below.
    return conn.drain(timeout: Duration.fromSecs(s: 10i64));
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

> **Call `drain` or `close` before a function that spawned readers returns, on every path.** kama drops locals last
> first, so an `Isolate` declared after the `Connection` is joined before the connection closes. If it is waiting in
> `next` for a message, it waits for ever, and so does the function. Closing the connection first ends every subscription, and
> with it the wait.

`drain` waits for other isolates to read. An isolate that owns the connection and also reads its subscriptions calls
`client.drain()`, reads each until `Ended`, and then `conn.close()`.

`conn.close()` does not wait for readers. It has the server send nothing more, waits until it says that everything published has
arrived, and ends the connection: a round trip, or 2 seconds when the server says nothing. What had come until then can still be
read. When the connection is down, it ends at once, and what was not sent is lost.

## When the connection is lost

The connection is made again by itself, for as long as it takes: to each known server in turn, with a wait between
rounds that grows from 100 ms to 8 s. The servers a cluster tells of are added to those you named. Every subscription is
made again.

- **What was not yet sent is kept and sent afterwards**, up to the pending limit. **What was handed to the operating
  system is never sent twice**, so it may be lost: core NATS promises no more. JetStream's acknowledgements close that gap.
- **What was published by others meanwhile is missed** by a core subscription, as it is by one that was not there.
- **A request that is waiting goes on waiting**, until its timeout. A `flush` that is waiting fails with `Disconnected`.
- **A subscriber too slow for its messages loses the newest**, once 65,536 messages or 64 MiB wait for it. An event says so
  and `subscription.dropped()` counts them; nobody else is slowed. `setLimits` changes the limit.
- **A publisher too fast for its connection waits**, once 8 MiB wait to be sent, and after 10 s fails with `PendingFull`.

`client.events()` tells what happens (`Connected`, `Disconnected`, `Reconnected`, `ConnectFailed`, `LameDuck`,
`Refused`, `SlowConsumer`, `BadHeaders`, `Closed`), and each event has a `message()` to log. `client.status()` and `client.stats()`
answer at any time. [examples/resilient](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/resilient/src/main.kama) sets up a service that starts before its server
does and logs every event.

## Moving to another server

`client.reconnect()` leaves the server and connects again: to have a renewed login used, to spread clients over a cluster that has
grown, or to move to another cluster, whose servers `client.setServers(urls:)` names.

```kama
import { core::println, std::time::Duration, nats::Connection, nats::Client, nats::NatsError };

fn Result<Unit, NatsError> move(ref Client client, const ref string servers) {
    // From the next connect on: these, those that their cluster tells of, and none of the ones before.
    Result<Unit, NatsError> named = client.setServers(urls: servers);
    match (give named) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    Result<Unit, NatsError> asked = client.reconnect();
    match (give asked) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    // It has begun; a flush waits until the next server is there.
    return client.flush(timeout: Duration.fromSecs(s: 10i64));
}

fn uint8 main() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { println(s: e.message()); return 1; } };
    Client client = conn.client();
    Result<Unit, NatsError> done = move(client: client, servers: "nats://127.0.0.1:4222");
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **Nothing published is lost.** The server says that it has everything before it is left, and what is published from then on goes
  to the next one. Should it say nothing for 2 seconds, it is left all the same, and the event `Disconnected` says so.
- **A queue group loses no message**: what had come is there to be read, and the rest goes to the group's others. A subscription
  that is in none misses what is published while there is no connection, as after any loss.
- **Requests go on waiting.** The server that is left has a quarter of a second after its last word, and more while answers come, so
  that JetStream's acknowledgements are not lost.
- **Another server is tried first**, and the present one last. While there is no connection, `reconnect()` has the next attempt come
  sooner.
- **Do not call it at every `LameDuck`.** A server that is about to stop sends its clients away a few at a time, over minutes; so all
  of them would come to the others at once.

## Logging in, and TLS

```kama
import { core::println, std::time::Duration, nats::Connection, nats::Client, nats::Config, nats::TlsSettings, nats::NatsError };

fn Result<Unit, NatsError> run() {
    // The servers of one cluster are separated by commas.
    Result<Config, NatsError> parsed = Config.parse(url: "tls://localhost:4223");
    Config config = match (give parsed) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Result<Unit, NatsError> named = config.setName(name: "orders");
    match (give named) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    Result<Unit, NatsError> login = config.setUser(user: "app", password: "secret");
    match (give login) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    // Without this, the system's own certificate authorities are trusted.
    TlsSettings tls = TlsSettings.required();
    tls.setTrustFile(path: "/etc/nats/ca.crt");
    tls.setIdentityFiles(certificate: "/etc/nats/client.crt", key: "/etc/nats/client.key", password: "");
    config.setTls(settings: give tls);

    Result<Connection, NatsError> made = Connection.connect(config: config);
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Client client = conn.client();
    return client.flush(timeout: Duration.fromSecs(s: 2i64));
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

| login | how |
|---|---|
| user and password, or token | `setUser`, `setToken`, or in the URL: `nats://app:secret@host`, `nats://token@host` |
| nkey | `setNkeySeed(seed:)` |
| a `.creds` file (JWT and nkey; Synadia Cloud and operator mode) | `setCredsFile(path:)`, read again at every connect; `setCreds(contents:)` when it is not in a file |
| something that changes | your own `Credentials`, with `setCredentials(provider:)`: it is asked at every connect |
| client certificate | `TlsSettings.setIdentityFiles` or `setIdentityPem` |

`tls://` refuses a server without TLS. `nats://` turns to TLS when the server requires it, and is then not used without it again. The server's certificate and
its name are verified unless `setVerify` says otherwise, and `setFirst(on: true)` is for servers with `handshake_first`.
`nats::nkeys::KeyPair` makes and uses keys.

## Over WebSocket

`ws://` and `wss://` connect to a server's port for WebSocket (`websocket { … }` in its configuration), for where only HTTP gets
through: behind a gateway, or out of a network that lets nothing pass but port 443. All that this page describes is the same over it.

```kama
import { core::println, std::io::IoError, std::fs::readText, std::memory::Owned, std::time::Duration,
         nats::Connection, nats::Client, nats::Config, nats::Headers, nats::WebSocketHeaders, nats::NatsError };

// The HTTP headers of each connect and reconnect, for a gateway whose tokens run out. One that stays as it is needs only
// `config.setWebSocketHeader(name:, value:)`.
type resource GatewayToken implements WebSocketHeaders, Sendable {
    string path;
    public ctor at(string path) { this.path = give path; }
    public fn Result<Headers, NatsError> headers() {
        Result<string, IoError> read = readText(path: this.path);
        string token = match (give read) { case Ok(value: t): give t; case Err(error: e): { return Result::Err(error: NatsError::Local(error: e)); } };
        Headers all = Headers.empty();
        Result<Unit, NatsError> added = all.add(name: "Authorization", value: "Bearer ".concat(other: token.trim()));
        match (give added) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
        return Result::Ok(value: give all);
    }
    public const fn Owned<WebSocketHeaders> fork() { Owned<WebSocketHeaders> other = new GatewayToken.at(path: copy this.path); return give other; }
}

fn Result<Unit, NatsError> run() {
    Result<Config, NatsError> parsed = Config.parse(url: "ws://127.0.0.1:8080/nats?region=eu");
    Config config = match (give parsed) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Owned<WebSocketHeaders> token = new GatewayToken.at(path: "/etc/nats/gateway-token");
    config.setWebSocketHeaders(source: give token);
    // A gateway ends a connection that is silent, often after a minute. NATS itself says something every two.
    Result<Unit, NatsError> pings = config.setPing(interval: Duration.fromSecs(s: 30i64), outstanding: 2);
    match (give pings) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    // The servers tell of each other by addresses that may be good only behind the gateway.
    config.setDiscover(on: false);

    Result<Connection, NatsError> made = Connection.connect(config: config);
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Client client = conn.client();
    return client.flush(timeout: Duration.fromSecs(s: 2i64));
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **The port is 80, and 443 for `wss://`,** when the URL has none; for these two it may have a path and a query. Neither those nor any
  header's value is ever in an error or an event, as they may have a token in them.
- **TLS is set as for `tls://`**, with `setTls`: whom to trust, and a client certificate.
- **The servers of one list are all WebSocket or none is.** A running connection can go from one kind to the other: `setServers`, then
  `reconnect`.
- **When the servers of a cluster can be reached one by one**, leave discovery on, and give each the address by which it is known outside
  (`websocket { advertise: "n1.example.com:443" }`). They are asked for with the same path and headers.
- **An error says what is wrong with a port** where that can be known: `ws://` to the one for NATS, or to one that takes only TLS, or
  `wss://` to one that has none. But `nats://` to a port for WebSocket only times out, since such a server waits to be spoken to.
- **Nothing is compressed**, whatever the server offers.

## JetStream

A stream keeps messages; a consumer remembers how far its readers have come. The server needs JetStream on
(`nats-server -js`).

```kama
import { core::println, std::time::Duration, nats::Connection, nats::NatsError, nats::jetstream::JetStream, nats::jetstream::StreamConfig,
         nats::jetstream::StreamInfo, nats::jetstream::ConsumerConfig, nats::jetstream::ConsumerInfo, nats::jetstream::PubAck,
         nats::jetstream::Consumer, nats::jetstream::Messages, nats::jetstream::Delivery };

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    JetStream js = JetStream.of(client: conn.client());

    StreamConfig stream = StreamConfig.make(name: "ORDERS");
    stream.addSubject(subject: "orders.>");
    Result<StreamInfo, NatsError> kept = js.createOrUpdateStream(config: stream);
    match (give kept) { case Ok(value: i): { } case Err(error: e): { return Result::Err(error: give e); } };
    Result<ConsumerInfo, NatsError> consumer = js.createOrUpdateConsumer(stream: "ORDERS", config: ConsumerConfig.durable(name: "billing"));
    match (give consumer) { case Ok(value: i): { } case Err(error: e): { return Result::Err(error: give e); } };

    // `Ok` once the stream has the message.
    Result<PubAck, NatsError> stored = js.publishText(subject: "orders.new", text: "one coffee");
    match (give stored) { case Ok(value: ack): { } case Err(error: e): { return Result::Err(error: give e); } };

    Consumer billing = js.consumer(stream: "ORDERS", name: "billing");
    Result<Messages, NatsError> begun = billing.messages();
    Messages orders = match (give begun) { case Ok(value: m): give m; case Err(error: e): { return Result::Err(error: give e); } };
    while (true) {
        // A service waits without a timeout. This program ends when no order has come for a second.
        Result<Optional<Delivery>, NatsError> got = orders.next(timeout: Optional::Some(value: Duration.fromSecs(s: 1i64)));
        Optional<Delivery> came = match (give got) { case Ok(value: d): give d; case Err(error: e): { return Result::Err(error: give e); } };
        Delivery order = match (give came) { case Some(value: d): give d; case None: { break; } };
        println(s: match (order.text()) { case Ok(value: t): give t; case Err(error: e): "(not text)"; });
        Result<Unit, NatsError> acked = order.ack();
        match (give acked) { case Ok(value: u): { } case Err(error: e): { return Result::Err(error: give e); } };
    }
    return js.deleteStream(name: "ORDERS");
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **Publishing.** `publish` waits for the stream's acknowledgement, and tries again when the server says nobody is
  there, as it does while a cluster elects a leader. `startPublish` sends now and gives a `PendingAck` to wait for later,
  which is how to publish fast; it is not tried again by itself. With `PublishOptions.setId`, a message published again within the stream's duplicate
  window is kept once, so **publish again after a `Timeout` only with an id**. The options also set a message's time to live
  and what the stream's last sequence must be.
- **Publishing together.** `publishBatch(batch:)` has a stream keep all messages of a `PublishBatch` or none, next to one another. Fill it with
  `add`, `addText` and `addWith`; nothing is sent before `publishBatch`. What its messages expect of the stream is checked for all at once: if
  one is wrong, none is kept, and `isConflict()` says so. After a `Timeout` the whole batch may be there, or nothing of it: with an id on
  every message it can be published again, and `isDuplicate()` then says that it was kept before. It takes nats-server 2.12, a stream with
  `setAllowAtomicPublish(on: true)`, and no more than 1,000 messages.
- **Publishing later.** `schedule(subject:, schedule:, data:)` has the stream send a message by itself: once with `Schedule.at(time:, target:)`
  (nats-server 2.12), or again and again with `Schedule.every(interval:, target:)` or `Schedule.cron(expression:, target:)` (2.14). The stream needs
  `setAllowSchedules(on: true)`. [An example](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/reminders/src/main.kama) has reminders
  that are ended in time.
  - The schedule is a message on `subject`, one for each, and what it sends goes to `target`, another subject of the same stream. Read that with a
    consumer: a `subscribe` does not get it. A consumer of the whole stream gets the schedules too; they have the header `Nats-Schedule`.
  - **To end one**, purge its subject (`purgeStream` with `Purge.setFilter`), or end it in the same step as a publish, with
    `PublishOptions.setEndsSchedule`: when it was sent already, that publish is refused, and `isConflict()` says so. In the milliseconds in which it
    is sent both may happen, so that must be harmless.
  - **Whatever removes the schedule ends it, without a word**: the stream's age, unless its options say `setNeverExpires()`, for which the stream
    needs `setAllowMessageTtl(on: true)`; another of its limits; an `ack` in a work queue. A stream with `Retention::Interest` keeps none that no
    consumer reads, though it acknowledges it.
  - It goes by the server's clock, and a time that has passed is now. A server that was down sends what it missed when it is back, once. Only the
    first message of a schedule that repeats is lost when the server crashed before its time: it then begins anew.
  - To change one, schedule again on its subject. An id (`PublishOptions.setId`) must then be a new one, or the change is dropped as a duplicate.
  - The stream is asked first whether it can do this, as an older server would keep the message and never send it. `startSchedule` does not ask, for
    many at once.
- **Reading.** `messages()` goes on for ever: it asks for more as you read, notices a silent server when two
  heartbeats are missed (30 s; `ConsumeOptions.setExpires` makes it less), and asks again after a reconnect. `fetch(count:, wait:)` gets one batch, and `next(timeout:)` one message.
- **Taking turns.** Readers of one consumer can have a priority group (`ConsumerConfig.setPriorityGroup`, nats-server 2.11), and then each says
  how it takes its turn, with `ConsumeOptions.setGroup` for `messagesWith` and `FetchOptions.setGroup` for `fetchWith`:
  - `Turn::Pinned`: one reader is served, and the others stand by until it is gone. Only with `messagesWith`.
  - `Turn::Overflow(minPending:, minAckPending:)`: served only when there is enough to do, as for a second region that helps out.
  - `Turn::Prioritized(priority:)`: the lowest number is served first (nats-server 2.12).
- **One reader and its standby.** `messages.isPinned()` says whether this reader is the one that is served, as far as it knows. [An
  example](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/standby_worker/src/main.kama) has all of what follows.
  - **It is no lock.** A reader may still be at work on what it has when the next one is served, so handling a message twice must be harmless.
  - A pin lasts for `ConsumerConfig.setPinTimeout` after the last request, 2 minutes unless set, and so long do the others wait after a
    reader that died. The client asks in time, but only inside `next`: a message that takes longer than about half of it may lose the pin.
  - **A reader that ends hands over**: `stop()`, deal with what still comes, and then `js.unpinConsumer(…)` if `isPinned()`. nats-server 2.11 gives
    what waits already to the next one only when that asks anew, up to 30 s later.
  - A reader that remembers something between messages compares their `pinId()`: when it changes, another may have been at work in
    between.
  - If a new reader has nothing though messages wait, the server may have pinned one that is gone: a request outlives its reader by up
    to 30 s (`ConsumeOptions.setExpires`). `unpinConsumer` ends that, too.
  - The login needs `$JS.API.CONSUMER.INFO.<stream>.<consumer>` to read this way, and `$JS.API.CONSUMER.UNPIN.<stream>.<consumer>` to hand over.
- **Acknowledging.** `ack`, or `ackSync` to know that the server has it; `nak` or `nakAfter` to have it again; `term` never
  to; `inProgress` for more time. A message left alone comes again after the consumer's ack wait (30 s), so **handling one
  twice must be harmless**.
- **Reading in order.** `js.ordered(stream:, subject:)` gives every message once, in order, with nothing to acknowledge. It
  makes its own consumer, and makes it again where it left off when one is lost, its server's death included.
- **Reading without a consumer.** `getMessage` and `getLastMessage` read one stored message. `getMessages(stream:, range:)` reads
  those from a sequence or a time on, of one subject if you like, and `getLastMessages(stream:, subjects:, asOf:)` the last one of
  each of up to 1,024 subjects, now or at a point in the past. Both give `StoredMessages`: call `next()` until it says `None`. They ask
  for up to 1,000 messages or 8 MiB at a time, and need a stream with `setAllowDirect(on: true)`.
- **Beginning again.** `resetConsumer(stream:, name:)` puts a consumer back to after what is acknowledged, and
  `resetConsumerTo(stream:, name:, sequence:)` to any message, if it delivers all or from a start, without making it anew and under those who read
  it (nats-server 2.14). The login needs `$JS.API.CONSUMER.INFO.<stream>.<consumer>` too, as the consumer is asked for first. **Going forward skips
  without a word**, also past the stream's end; with `Retention::Interest` what is skipped is deleted.
- **Managing.** Streams, consumers and stored messages can be made, changed, listed, purged, paused and deleted. A server
  setting this version has no name for goes through `setField(name:, json:)`.

## Key-value buckets

```kama
import { core::println, nats::Connection, nats::NatsError, nats::jetstream::JetStream, nats::kv::Bucket, nats::kv::BucketConfig, nats::kv::Entry };

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    JetStream js = JetStream.of(client: conn.client());
    Result<Bucket, NatsError> opened = Bucket.makeOrUpdate(js: copy js, config: BucketConfig.make(bucket: "settings"));
    Bucket settings = match (give opened) { case Ok(value: b): give b; case Err(error: e): { return Result::Err(error: give e); } };

    Result<uint64, NatsError> put = settings.putText(key: "app.theme", text: "dark");
    uint64 revision = match (give put) { case Ok(value: r): r; case Err(error: e): { return Result::Err(error: give e); } };

    // Only if nobody has changed it since.
    Result<uint64, NatsError> updated = settings.update(key: "app.theme", value: "light".bytes(), revision: revision);
    match (give updated) {
        case Ok(value: r): { }
        case Err(error: e): { if (e.isConflict()) { println(s: "somebody else was first"); } return Result::Err(error: give e); }
    };

    Result<Optional<Entry>, NatsError> got = settings.get(key: "app.theme");
    Optional<Entry> found = match (give got) { case Ok(value: x): give x; case Err(error: e): { return Result::Err(error: give e); } };
    match (found) {
        case Some(value: e): { println(s: match (e.text()) { case Ok(value: t): give t; case Err(error: x): "(not text)"; }); }
        case None: { println(s: "(not there)"); }
    };
    return Bucket::destroy(js: js, bucket: "settings");
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

`watch(pattern:)` gives what is there, then `UpToDate`, then each change as it happens. `create` succeeds only for a key that
is not there, `createFor` lets it expire, `history` has a key's earlier values, `remove` keeps them and `purge` does not.

`getMany(keys:)` reads many keys with one request for up to 1,024 of them, and one more for every 8 MiB of values. It answers in
the order of the keys, with `None` where `get` would say `None`. With a round trip of 20 ms to the server, 1,000 small values took
about 30 ms like this, and 22 s with one `get` after another. `entries(pattern:)` gives every key that has a value, with its value, however
many there are.

`commit(changes:)` changes several keys together, or none of them. `KeyChanges` has the bucket's own methods: `put`, `create`, `update`
at a revision, `remove`, `purge`. So an amount can move from one key to another: read both with `getMany`, `update` each at the revision it was read
at, and read again when `isConflict()` says that somebody else was first. It takes nats-server 2.12 and a bucket whose configuration has
`setAllowAtomicPublish(on: true)`, which `makeOrUpdate` can give to one that is there. Whoever reads both keys at that moment may still see one
as it was and the other as it is.

After a `Timeout`, a `put` may still be stored a while later, when a server that was stuck goes on, and then over a value that is newer.
Where that matters, change the key with `update` at the revision that was read: a change that comes too late is refused.

In a bucket that is replicated, or mirrored, `get` and `getMany` may be answered by a replica or a mirror that is a moment behind. `setReadFromLeader(on: true)`
always reads what was last written; `getMany` then takes a request for each key, 64 at a time.

**A bucket can mirror another**, for reading near by, or when the other is out of reach: on a leaf node, say, of a bucket in the hub.

```kama
StreamSource source = StreamSource.make(stream: "settings");     // the other bucket
source.setDomain(domain: "hub");                                 // when it is in another JetStream domain
BucketConfig config = BucketConfig.make(bucket: "settings");     // the mirror; it may have the same name there
config.setMirror(source: source);
Result<Bucket, NatsError> opened = Bucket.makeOrUpdate(js: copy js, config: give config);
```

It is read and watched like any bucket. What is put, deleted or committed through it goes to the bucket it mirrors, and comes back from
there, so a `get` right after a `put` may have the old value; after `setReadFromLeader(on: true)`, `get`, `getRevision` and `getMany` ask that
bucket itself. While it is out of reach, reading goes on and a put is an error. Revisions are the same in both, so `update` works as
ever. A mirror has its own `setHistory` and `setTtl`. `Bucket.open` finds all this out by itself, for a mirror that another client made as well.

**A bucket can take in others** beside what is put into it (`addSource`, for each): there, of two values of a key the last to come counts,
and revisions are its own. `StreamSource.setFilter` takes some keys alone, by a pattern such as `app.>`; `addSubjectTransform` lets a source rename
its keys, or bring them from a stream that is no bucket.

A mirror may have a filter only when the other bucket is in another domain. In the same domain nats-server has every mirror answer for the
bucket it mirrors, and one that lacks some keys would tell all its readers that these are not there. So `setMirror` refuses that, and
`addSource` does it instead. Other clients make such mirrors: if a `get` finds nothing now and then where there is a value, look for one.

## Object stores

For files, and whatever else is too large for one message. An object is cut into chunks, and comes back whole and checked
against its digest. Every NATS client reads the same stores.

```kama
import { core::println, nats::Connection, nats::NatsError, nats::jetstream::JetStream, nats::object::ObjectStore, nats::object::ObjectStoreConfig,
         nats::object::ObjectInfo };

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    JetStream js = JetStream.of(client: conn.client());
    Result<ObjectStore, NatsError> opened = ObjectStore.makeOrUpdate(js: copy js, config: ObjectStoreConfig.make(bucket: "files"));
    ObjectStore files = match (give opened) { case Ok(value: s): give s; case Err(error: e): { return Result::Err(error: give e); } };

    // `putFile` stores a file, `putBytes` what is in memory, and `put` whatever a `std::io::Reader` gives.
    Result<ObjectInfo, NatsError> put = files.putText(name: "notes/today.txt", text: "all is well");
    ObjectInfo stored = match (give put) { case Ok(value: i): give i; case Err(error: e): { return Result::Err(error: give e); } };
    uint64 size = stored.size();
    println(s: "${size} bytes");

    // `getFile` writes a file, and `get` gives a reader, for what does not fit in memory.
    Result<Optional<string>, NatsError> got = files.getText(name: "notes/today.txt");
    Optional<string> found = match (give got) { case Ok(value: x): give x; case Err(error: e): { return Result::Err(error: give e); } };
    println(s: match (give found) { case Some(value: t): give t; case None: "(not there)"; });
    return ObjectStore::destroy(js: js, bucket: "files");
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **An object is replaced at once, or not at all.** Until a put is whole, everyone gets the one before; when it fails, that
  one stays. A put is not tried again by itself, since its source cannot be read twice. After a `Timeout` it may have been
  stored.
- **The end of a read is the proof.** `ObjectReader.next` gives chunk after chunk, and `None` once the digest is right. When
  it is wrong, the last chunk is an error instead. `getBytes`, `getText` and `getFile` give nothing that was not checked, and
  `getFile` leaves the file that was there until then.
- **About 8 MiB of an object is in memory at a time**, in either direction. A read goes on after a reconnect.
- **More than bytes.** `updateMeta` changes a name, a description, headers and metadata; `addLink` makes a name for an
  object of this bucket or another; `remove`, `list` and `watch` do what they do for keys; `seal` ends all change.

## Services

A service answers requests under a name and a version, and anyone can find it, ask what it is and see how it does: with the
`nats` command (`nats micro ls`, `nats micro stats greeter`), from kama, or from any other NATS client. Run it as often as there
is work for. The instances share its requests, and need no other registry than NATS.

```kama
import { core::println, std::collections::DynamicArray, std::concurrent::Isolate, std::time::Duration, nats::Connection, nats::Client, nats::Message, nats::NatsError,
         nats::service::Service, nats::service::ServiceConfig, nats::service::EndpointConfig, nats::service::Endpoint, nats::service::Request,
         nats::service::Discovery, nats::service::ServicePing };

fn void greet(Endpoint requests) {
    while (true) {
        Result<Optional<Request>, NatsError> got = requests.next(timeout: Optional::None);
        // An error is the end: the service has stopped.
        Optional<Request> came = match (give got) { case Ok(value: r): give r; case Err(error: e): { return; } };
        Request request = match (give came) { case Some(value: r): give r; case None: { continue; } };
        match (request.text()) {
            case Ok(value: name): { _ = request.respondText(text: "hello, ${name}"); }
            case Err(error: e): { _ = request.respondError(code: 400, description: e.message()); }
        };
        // Dropped here, and counted.
    }
}

fn Result<Unit, NatsError> use(Client client) {
    Result<Message, NatsError> asked = client.requestText(subject: "greet", text: "joe", timeout: Duration.fromSecs(s: 2i64));
    Message answer = match (give asked) { case Ok(value: m): give m; case Err(error: e): { return Result::Err(error: give e); } };
    println(s: match (answer.text()) { case Ok(value: t): give t; case Err(error: e): "(not text)"; });

    Discovery greeters = Discovery.of(client: give client);
    greeters.setName(name: "greeter");
    Result<DynamicArray<ServicePing>, NatsError> found = greeters.ping();
    DynamicArray<ServicePing> all = match (give found) { case Ok(value: x): give x; case Err(error: e): { return Result::Err(error: give e); } };
    foreach (const ref ServicePing p in all) { string id = p.id(); println(s: "greeter ${id} is there"); }
    return Result::Ok(value: Unit::Unit);
}

fn Result<Unit, NatsError> run() {
    Result<Connection, NatsError> made = Connection.open(url: "nats://127.0.0.1:4222");
    Connection conn = match (give made) { case Ok(value: c): give c; case Err(error: e): { return Result::Err(error: give e); } };
    Result<Service, NatsError> started = Service.start(client: conn.client(), config: ServiceConfig.make(name: "greeter", version: "1.0.0"));
    Service service = match (give started) { case Ok(value: s): give s; case Err(error: e): { return Result::Err(error: give e); } };
    Result<Endpoint, NatsError> added = service.addEndpoint(config: EndpointConfig.make(name: "greet"));
    Endpoint requests = match (give added) { case Ok(value: e): give e; case Err(error: e): { return Result::Err(error: give e); } };
    Isolate reader = spawn greet(requests: give requests);

    Result<Unit, NatsError> used = use(client: conn.client());
    // Before `reader` is dropped, on every path.
    service.stop();
    return give used;
}

fn uint8 main() {
    Result<Unit, NatsError> done = run();
    return match (done) { case Ok(value: u): 0ui8; case Err(error: e): { println(s: e.message()); := 1ui8; } };
}
```

- **An endpoint is a queue you read**, as a subscription is, one request at a time. When one reader is too slow, `share()` gives
  another isolate a reader of the same endpoint: each request goes to one of them, and they are counted together. A `Request` may
  also be handed to another isolate and answered there.
- **A request is counted when it is dropped**, with the time since `next` gave it. `respondError` counts it as failed. One that is
  dropped without an answer leaves its caller waiting, so answer on every path.
- **Subjects and queue groups.** An endpoint listens on its name, unless `setSubject` says another. `service.group(name: "orders")`
  puts `orders.` before those of its endpoints. All are in the queue group `q`; `setQueue` names another, and with `setNoQueue`
  every instance gets every request, which finds the fastest.
- **Stopping loses nothing.** `service.stop()` takes no more requests, hands out those that have come, and then `next` says
  `Ended`. Call it, or `drain` or `close` on the connection, before a function that spawned readers returns, as for
  [subscriptions](#ending-without-losing-anything).
- **Asking a service.** An error is an answer like any other: `ServiceError::of(message:)` tells whether a message is one.
  `Discovery` finds services with `ping`, `info` and `stats`. It gathers answers for up to 2 s, or until none has come for 300 ms
  (`setWait`), so one that is slow may be missing.
- **Permissions.** A service listens on `$SRV.>`. A user who may not has a service that works and that nobody finds, and
  the connection's `Refused` events say so.

## Errors

Everything that can fail answers `Result<…, NatsError>`, and `message()` puts any of them in words.

| error | means |
|---|---|
| `Config`, `Subject`, `Usage`, `Value` | what was asked for is not valid; nothing was sent |
| `MaxPayload` | larger than the server takes |
| `Timeout` | no answer in time. A publish or a request **may have arrived**, or may yet |
| `NoResponders` | nobody listens on that subject |
| `PendingFull` | the connection cannot keep up, or has been away too long |
| `Disconnected` | the connection was lost while waiting |
| `Closed` | the connection is closed for good |
| `Ended` | the subscription has ended, and all it had has been read |
| `Server` | the server refused, in its own words; `serverKind()` to match on |
| `Api` | JetStream refused; `apiCode()`, `isNotFound()`, `isConflict()` and `isDuplicate()` to match on |
| `Connect` | no server could be reached; it has the reason for each |
| `Local` | a file or a reader of yours failed, not the connection |
| `Tls`, `WebSocket`, `Credentials`, `Io`, `Protocol`, `Unresponsive` | the connection, or making it, failed |

A connection closes for good when you close it, or when reconnecting is off or used up (`setReconnect`,
`setMaxReconnects`). A login that is refused while reconnecting does not end it, since credentials are renewed: each refusal is
a `ConnectFailed` event whose `error()` says so (`kind().isAuth()`), and an application that knows better may close.

## Examples

Each is a project of its own that reads `NATS_URL` and checks its own result. `tools/check-examples.sh` runs them all.

| | |
|---|---|
| [quickstart](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/quickstart/src/main.kama) | publish and subscribe |
| [request_reply](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/request_reply/src/main.kama) | a service and its client; a hundred requests at once |
| [queue_workers](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/queue_workers/src/main.kama) | four isolates share the work, and end without losing any |
| [jetstream_worker](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/jetstream_worker/src/main.kama) | a work queue: publish with ids, handle, acknowledge |
| [reminders](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/reminders/src/main.kama) | messages that the stream sends later, unless they are ended in time |
| [standby_worker](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/standby_worker/src/main.kama) | one worker at work and one that stands by, and the change from one to the other |
| [key_value](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/key_value/src/main.kama) | settings that are watched, read and changed together, and a counter many can change |
| [object_store](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/object_store/src/main.kama) | a file put, described, linked to, listed, and got back |
| [service](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/service/src/main.kama) | a service with two endpoints, five readers and an error; found, and its statistics read |
| [resilient](https://github.com/cosmic-canopy/kama-nats/blob/main/examples/resilient/src/main.kama) | what a long-running service sets and logs |

## Tests

```sh
tools/test.sh                          # the unit tests, debug and release; no server needed
tools/test-integration.sh              # the live tests; it downloads and starts its own nats-servers
tools/check-readme.sh                  # the programs above
tools/check-examples.sh
```

The live tests need no Docker. They kill servers under load, end a stream's leader twice, and check that nothing is lost,
doubled or out of order. `tools/test-integration.sh --server 2.11.17` picks a server version, and `--over wss` has them all
go over WebSocket.

## License

Licensed under either of [Apache License 2.0](https://github.com/cosmic-canopy/kama-nats/blob/main/LICENSE-APACHE) or [MIT](https://github.com/cosmic-canopy/kama-nats/blob/main/LICENSE-MIT), at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for inclusion in this package by you, as
defined in the Apache-2.0 license, shall be dual licensed as above, without any additional terms or conditions.
