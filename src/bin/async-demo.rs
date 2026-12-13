//! Async on WASI 0.3: awaits on host timers, futures polled concurrently, a
//! spawned task and a component-model stream, all driven from a plain
//! `fn main` via `block_on`.

use wasip3::clocks::monotonic_clock;
use wasip3::wit_bindgen::{block_on, spawn_local};

const MS: u64 = 1_000_000; // WASI durations are nanoseconds

fn main() {
    println!("Async demo on WASI 0.3");
    let total = block_on(async_main());
    println!("Done, total = {total}");
}

async fn async_main() -> u64 {
    let started = monotonic_clock::now();

    // 1. A single await on a host timer.
    let first = slow_square(3, 20).await;
    println!("sequential: {first}");

    // 2. Three futures polled concurrently inside this one task.
    let (a, b, c) = futures::join!(
        slow_square(4, 30),
        slow_square(5, 10),
        slow_square(6, 20)
    );
    println!("joined: {a} {b} {c}");

    // 3. A spawned task feeding a component-model stream that we read here.
    let (mut tx, mut rx) = wasip3::wit_stream::new::<u8>();
    let producer = spawn_local(async move {
        let mut sent = 0u64;
        for word in ["alpha ", "beta ", "gamma"] {
            monotonic_clock::wait_for(5 * MS).await;
            let rest = tx.write_all(word.as_bytes().to_vec()).await;
            assert!(rest.is_empty());
            sent += 1;
        }
        sent
    });

    let mut received = String::new();
    while let Some(byte) = rx.next().await {
        received.push(byte as char);
    }
    let chunks = producer.await.expect("producer was cancelled");
    println!("stream: {received:?} in {chunks} chunks");

    let elapsed_ms = (monotonic_clock::now() - started) / MS;
    println!("elapsed: {elapsed_ms} ms");

    first + a + b + c + chunks
}

async fn slow_square(n: u64, delay_ms: u64) -> u64 {
    println!("  slow_square({n}): waiting {delay_ms} ms");
    monotonic_clock::wait_for(delay_ms * MS).await;
    let result = n * n;
    println!("  slow_square({n}): done");
    result
}
