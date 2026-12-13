//! Rust program that calls a JavaScript component (js/text_format.js) and a
//! C++ component (cpp/text_stats.cpp) through the interfaces in
//! wit/polyglot.wit.
//!
//! On its own this binary has unsatisfied imports, so `cargo run` cannot
//! start it. Use `./build-polyglot.sh js`, which also builds both components
//! and composes everything into target/polyglot/polyglot-js.wasm.

wit_bindgen::generate!({ path: "wit", world: "app-js" });

use demo::polyglot::{text_format, text_stats};

fn main() {
    let text = "debugging across three languages";

    // JavaScript
    let title = text_format::title_case(text);
    println!("title: {title}");
    let acronym = text_format::acronym(text);
    println!("acronym: {acronym}");

    // C++
    let stats = text_stats::analyze(&title);
    println!("{} words, longest: {:?}", stats.words, stats.longest);
    let value = text_stats::fib(stats.words);
    println!("fib({}) = {value}", stats.words);
}
