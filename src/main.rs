use std::thread;
use std::time::Instant;

fn main() {
    println!("Hello from Rust on WASI 0.3.3!");

    let numbers: Vec<u64> = (1..=10).collect();
    println!("Numbers: {numbers:?}");

    let sum: u64 = numbers.iter().sum();
    println!("Sum: {sum}");

    let args: Vec<String> = std::env::args().skip(1).collect();
    println!("Args: {args:?}");

    let mut env: Vec<(String, String)> = std::env::vars().collect();
    env.sort();
    println!("Environment pairs: {}", env.len());

    let started = Instant::now();
    let mut acc: u64 = 0;
    for i in 0..1_000_000u64 {
        acc = acc.wrapping_add(i);
    }
    println!("Checksum: {acc} in {} ms", started.elapsed().as_millis());

    // Cooperative threading: WASI 0.3.3's headline feature. Each worker runs
    // on its own cooperative thread inside the component instance.
    run_threading_test();

    println!("Done.");
}

fn worker(id: u64, upto: u64) -> u64 {
    let mut total: u64 = 0;
    for n in 1..=upto {
        total += n * id;
        if n % 2 == 0 {
            thread::yield_now();
        }
    }
    println!("  worker {id}: total = {total}");
    total
}

fn run_threading_test() {
    println!("Spawning workers...");
    let handles: Vec<thread::JoinHandle<u64>> = (1..=3u64)
        .map(|id| thread::spawn(move || worker(id, 4)))
        .collect();

    let mut grand_total: u64 = 0;
    for handle in handles {
        let part = handle.join().expect("worker panicked");
        grand_total += part;
    }
    println!("Grand total: {grand_total}");
}
