//! Rust program that calls a Python component (python/text_tools.py) and a
//! C++ component (cpp/text_stats.cpp) through the interfaces in
//! wit/polyglot.wit.
//!
//! On its own this binary has unsatisfied imports, so `cargo run` cannot
//! start it. Use `./build-polyglot.sh py`, which also builds both components
//! and composes everything into target/polyglot/polyglot-py.wasm.

wit_bindgen::generate!({ path: "wit", world: "app-py" });

use demo::polyglot::{text_stats, text_tools};

fn main() {
    let text = "debugging across three languages";

    // Python
    let reversed = text_tools::reverse_words(text);
    println!("reversed: {reversed}");
    let vowels = text_tools::count_vowels(text);
    println!("vowels: {vowels}");

    // C++
    let stats = text_stats::analyze(&reversed);
    println!("{} words, longest: {:?}", stats.words, stats.longest);
    let value = text_stats::fib(vowels);
    println!("fib({vowels}) = {value}");
}
