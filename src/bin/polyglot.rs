//! Rust program that calls into a C++ component (cpp/text_stats.cpp) through
//! the demo:polyglot/text-stats interface in wit/polyglot.wit.
//!
//! On its own this binary has an unsatisfied import, so `cargo run` cannot
//! start it. Use ./build-polyglot.sh, which also builds the C++ component and
//! composes the two into target/polyglot/polyglot.wasm.

wit_bindgen::generate!({ path: "wit", world: "app" });

use demo::polyglot::text_stats;

fn main() {
    let text = "debugging across languages with wasmtime";
    let stats = text_stats::analyze(text);
    println!("{} words, longest: {:?}", stats.words, stats.longest);

    let mut total: u64 = 0;
    for n in [10, 20, 50] {
        let value = text_stats::fib(n);
        println!("fib({n}) = {value}");
        total += value;
    }
    println!("total = {total}");
}
