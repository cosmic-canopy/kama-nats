// How fast async-nats, the official client for Rust, does what bench/src/main.kama does: the same settings (BENCH_WHAT, BENCH_MSGS,
// BENCH_SIZE, BENCH_BATCH, NATS_URL) and the same line as a result. One connection, and no TLS. It has core-pub, core-sub, request, js-one,
// js-batch, js-window and js-read.
//
// BENCH_THREADS=1 has it run on one thread; without it, it has tokio's usual runtime with a thread for each core.
use async_nats::{jetstream, jetstream::consumer::pull, Client};
use bytes::Bytes;
use futures_util::StreamExt;
use std::{collections::VecDeque, future::IntoFuture, time::{Duration, Instant}};

type Fault = Box<dyn std::error::Error + Send + Sync>;

fn setting(name: &str, without: usize) -> usize {
    std::env::var(name).ok().filter(|t| !t.is_empty()).map_or(without, |t| t.parse().expect("a number"))
}

fn main() -> Result<(), Fault> {
    let mut runtime = if setting("BENCH_THREADS", 0) == 1 { tokio::runtime::Builder::new_current_thread() } else { tokio::runtime::Builder::new_multi_thread() };
    let runtime = runtime.enable_all().build()?;
    // In a task, as a program's work is: what `block_on` is given itself runs outside the workers, and each wake would cross to another thread.
    runtime.block_on(async { tokio::spawn(measure()).await? })
}

async fn measure() -> Result<(), Fault> {
    let what = std::env::var("BENCH_WHAT").unwrap_or("js-batch".into());
    let (messages, batch) = (setting("BENCH_MSGS", 100_000), setting("BENCH_BATCH", 500));
    let data = Bytes::from(vec![b'x'; setting("BENCH_SIZE", 128)]);
    let url = std::env::var("NATS_URL").unwrap_or("nats://127.0.0.1:4222".into());
    // Room for all that comes, or core-sub would drop what it has no time for.
    let client = async_nats::ConnectOptions::new().subscription_capacity(messages.max(65_536) + 1).connect(url).await?;
    let js = jetstream::new(client.clone());
    let mut times: Vec<Duration> = Vec::with_capacity(messages);
    let mut from = Instant::now();
    match what.as_str() {
        "core-pub" => {
            let mut back = client.subscribe("bench-rust.done").await?;
            for _ in 0..messages { client.publish("plain.x", data.clone()).await?; }
            // `flush` only writes; the other two clients wait until the server has had everything.
            client.publish("bench-rust.done", Bytes::new()).await?;
            client.flush().await?;
            back.next().await.ok_or("the connection ended")?;
        }
        "core-sub" => {
            let mut sub = client.subscribe("plain.x").await?;
            client.flush().await?;
            for i in 0..messages {
                tokio::time::timeout(Duration::from_secs(10), sub.next()).await?.ok_or("the subscription ended")?;
                if i == 0 { from = Instant::now(); }
            }
        }
        "request" => for _ in 0..messages {
            let since = Instant::now();
            client.request("plain.x", data.clone()).await?;
            times.push(since.elapsed());
        },
        "js-one" => for _ in 0..messages {
            let since = Instant::now();
            js.publish("bench.x", data.clone()).await?.await?;
            times.push(since.elapsed());
        },
        "js-batch" => {
            let mut left = messages;
            let mut waiting = Vec::with_capacity(batch);
            while left > 0 {
                let n = batch.min(left);
                left -= n;
                let since = Instant::now();
                for _ in 0..n { waiting.push(js.publish("bench.x", data.clone()).await?.into_future()); }
                for ack in waiting.drain(..) { ack.await?; }
                times.push(since.elapsed());
            }
        }
        "js-window" => {
            let (mut sent, mut waiting) = (0, VecDeque::with_capacity(batch));
            while sent < messages || !waiting.is_empty() {
                if sent < messages && waiting.len() < batch {
                    let since = Instant::now();
                    waiting.push_back((since, js.publish("bench.x", data.clone()).await?.into_future()));
                    sent += 1;
                } else if let Some((since, ack)) = waiting.pop_front() {
                    ack.await?;
                    times.push(since.elapsed());
                }
            }
        }
        "js-read" => read(&client, messages).await?,
        _ => return Err(format!("there is no measurement {what}").into()),
    }
    let span = from.elapsed();
    times.sort_unstable();
    let at = |share: usize| times.get(times.len().saturating_sub(1) * share / 100).map_or(0.0, |t| t.as_nanos() as f64 / 1000.0);
    println!("{} {:.1} {:.1}", (messages as f64 / span.as_secs_f64()) as u64, at(50), at(99));
    client.flush().await?;
    Ok(())
}

// 500 at a time, as both of the others ask for.
async fn read(client: &Client, messages: usize) -> Result<(), Fault> {
    let stream = jetstream::new(client.clone()).get_stream("BENCH").await?;
    let config = pull::Config { durable_name: Some("bench".into()), ..Default::default() };
    let consumer = stream.get_or_create_consumer("bench", config).await?;
    let mut all = consumer.stream().max_messages_per_batch(500).messages().await?;
    for _ in 0..messages {
        let message = tokio::time::timeout(Duration::from_secs(10), all.next()).await?.ok_or("the messages ended")??;
        message.ack().await?;
    }
    Ok(())
}
