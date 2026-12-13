//! Start of the chain Rust -> C++ -> Python -> JavaScript. This program calls
//! a C++ component (cpp/text_report.cpp), which calls a Python component
//! (python/text_headline.py), which calls a JavaScript component
//! (js/text_format.js). The interfaces are in wit/polyglot.wit.
//!
//! On its own this binary has an unsatisfied import, so `cargo run` cannot
//! start it. Use `./build-polyglot.sh chain`, which also builds the three
//! components and composes everything into target/polyglot/polyglot-chain.wasm.

wit_bindgen::generate!({ path: "wit", world: "app-chain" });

use demo::polyglot::text_report;

fn main() {
    let text = "debugging across four languages";

    // C++, which calls Python, which calls JavaScript
    let report = text_report::report(text);
    println!("report: {report}");

    // A second pass, after every debugger has attached during the first one.
    let again = text_report::report("one call through every component");
    println!("report: {again}");
}
