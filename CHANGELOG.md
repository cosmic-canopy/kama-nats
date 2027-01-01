# Changelog

All notable changes to this package are recorded here. The format follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), and versions follow
[SemVer](https://semver.org/). In 0.x, a minor bump may break.

## [Unreleased]

### Added
- **WebSocket connections**: `ws://` and `wss://`, with a path and a query for a proxy that goes by them. `Config.setWebSocketHeader` sets a header of
  the HTTP request that opens one, and `Config.setWebSocketHeaders` takes a `WebSocketHeaders` of yours that is asked at every connect, for a token that runs
  out. `NatsError::WebSocket` says what was wrong with the answer. Without compression.
- **Another connection when asked**: `Client.reconnect`, for a renewed login, or to go to another server. Nothing that was published is
  lost, nor a message of a queue group, and requests under way get their answers.
- **Other servers while it runs**: `Client.setServers`, from the next connect on.
- **Messages that a stream sends later**: `JetStream.schedule`, `scheduleText`, `scheduleWith` and `startSchedule`, with a `Schedule`: once at a
  time (from nats-server 2.12), or every so often or by a cron expression (from 2.14); with a life of its own, from the last message of another
  subject, in a time zone. For a stream with `StreamConfig.setAllowSchedules`. `PublishOptions.setEndsSchedule` ends one in the same step as a
  publish. A server that would keep a schedule and never act on it is found out first.
- **A consumer that begins again**, without being made anew: `JetStream.resetConsumer`, after what is acknowledged, and `resetConsumerTo`, from any
  message. From nats-server 2.14; an older one is an error at once.
- An example, `reminders`.

### Changed
- **Needs kama ≥ 0.9.1392.** Built with an older one, a connection takes more memory with every request it makes, publishes to a stream included, and
  never gives it back: kama's `Map` did so when entries come and go. That is so for all versions up to 0.3.0 as well; they build with 0.9.1392 from
  0.2.0 on, and have none of it then.
- A server that is named with `nats://` and was reached over TLS, as it required that, is not reached without TLS when the connection is made
  again. It was, if the server no longer offered it, and the login went out in the clear.
- **Publishing to a stream is faster**: with 500 at a time, on one machine, a quarter more messages a second for less than half the processor time.
- **Reading from a stream takes less processor time**, and so does any message that comes in, a little.

### Fixed
- `ObjectStore.getBytes` and `getText` took far more memory than the object needs, which macOS did not give back: a program that read a hundred
  objects of 10 MB one after another came to 648 MB, and now stays at 30.

## [0.3.0] - 2026-12-30

**Worth having for whoever calls `close`: it could lose what had just been published** (see Fixed). A range of `^0.2.0` does not take this version,
so change it to `^0.3.0`. Still needs **kama ≥ 0.9.1331**.

### Added
- **Readers that take turns** (priority groups, from nats-server 2.11): `ConsumerConfig.setPriorityGroup` and `setPinTimeout`, and for each reader
  `ConsumeOptions.setGroup` or `FetchOptions.setGroup` with a `Turn`. One reader is served while others stand by (`Turn::Pinned`), some only when
  there is enough to do (`Turn::Overflow`), or some before others (`Turn::Prioritized`, from 2.12).
- `Messages.isPinned`, `Delivery.pinId`, `JetStream.unpinConsumer`, `ConsumerInfo.pinnedId` and `pinnedSince`, and an example,
  `standby_worker`.
- `Consumer.fetchWith` with `FetchOptions`: messages, bytes, time and group of a fetch in one.
- **Buckets that mirror others or take from them**, in this JetStream domain or another: `BucketConfig.setMirror` and `addSource`. What is put
  into a mirror goes to the bucket it mirrors. A mirror of some keys alone is refused in the domain of the other bucket, as nats-server would have it
  answer for that one, and say that the rest are not there.
- `StreamSource.addSubjectTransform`, and what a source says: `stream`, `filter`, `subjectTransforms`, `apiPrefix`, `deliverPrefix`; `StreamConfig.mirror`
  and `sources`; `SourceInfo.error`, why a mirror or a source does not get on.

### Changed
- `ConsumeOptions` is a resource and no longer a value, as it has the group's name. **Breaking**: `b = a` moves it, and `copy a` copies it. `messagesWith` takes it by
  `const ref`, so calls stay as they are, but for `options: give o`, which becomes `options: o`.
- `Bucket.names` lists mirrors too. It goes by the names of the streams, `KV_…`, as nats.go will after its v1.56.0, so a stream of such a name that is no
  bucket is listed as well.
- `Bucket.create`, and `commit` with a `create` in it, look a deleted key up at the bucket's leader, whatever `setReadFromLeader` says.

### Fixed
- **`Connection.close` could lose what had just been published**, when much was coming in at that moment: up to 1,677 of 2,000 messages in a
  trial. In the same way a member of a queue group that closed took messages along that no other member then saw, and what was on its way to a
  JetStream reader came again only after its ack wait. Now the server is told to send nothing more, and has said that everything arrived,
  before the socket is closed. **So `close` takes a round trip, and 2 seconds when the server says nothing.** `drain` ends in the same way.
- **A bucket that mirrors another opened and seemed empty**, without an error, and nothing could be put into it. One that cannot be read
  rightly, as it changes the keys or mirrors what is no bucket, is an error of `Bucket.open` now.
- `Bucket.create` of a deleted key could fail as if the key had a value, when a replica or a mirror that was behind answered for the bucket.

## [0.2.0] - 2026-12-29

**On kama 0.9.1392 and later this version is needed: 0.1.0 does not build there.** A range of `^0.1.0` does not take it, so change it to
`^0.2.0`. Still needs **kama ≥ 0.9.1331**.

### Added
- **Requests with many answers**: `Client.requestMany`, until a time is over, and `requestManyWith`, also until a silence or a number
  of answers.
- **Many stored messages at once**: `JetStream.getMessages`, those of a range, and `getLastMessages`, the last of each of many
  subjects, now or at a point in the past. From any replica, without a consumer.
- **Many keys at once**: `Bucket.getMany`, and `Bucket.entries` for all that match a pattern.
- **Messages kept together or not at all**: `JetStream.publishBatch`, for a stream with `StreamConfig.setAllowAtomicPublish`. From nats-server
  2.12. `NatsError.isDuplicate` says that a batch was kept before.
- **Keys changed together or not at all**: `Bucket.commit` with `KeyChanges`, for a bucket with `BucketConfig.setAllowAtomicPublish`.

### Changed
- `Credentials.fork` and `Dialer.fork` are `const fn`s, and so is `KeyPair.duplicate`, so the package builds on kama
  0.9.1392, which reads a copy constructor's source as read-only (kama KR-677). **Breaking**: a provider or a dialer of a program's
  own declares its `fork` `const fn` too.

## [0.1.0] - 2026-12-29

The first version. Needs **kama ≥ 0.9.1331**.

### Added
- **Core NATS**: publish, subscribe, request and reply, queue groups, headers, flush and drain, from any number of isolates
  over one connection.
- **Reconnecting**: without limit unless one is set, over every server given or discovered, with subscriptions made again and
  unsent messages kept. Events, status and counters tell what happens.
- **Logging in**: user and password, token, nkey, JWT `.creds` files, and credentials of your own that may change.
- **TLS** with verification on by default, client certificates, and `handshake_first`.
- **JetStream**: publishing with acknowledgements, ids and expectations; streams, consumers and stored messages managed; pull
  consumers read in batches, one at a time or for ever; ordered reading.
- **Key-value buckets**: put, get, create, update by revision, delete, purge, history, keys, watch, and expiry per key.
- **Object stores**: files and streams of bytes put, got and checked against their digest; metadata, links, list, watch, seal.
- **Services**: endpoints that answer requests, in groups and queue groups, shared by any number of isolates; found and watched by
  the `nats` command and every client; and `Discovery`, to find others.
- `nats::nkeys`: nkeys made, read and used to sign.
