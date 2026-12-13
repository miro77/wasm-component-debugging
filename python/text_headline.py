"""Python implementation of the demo:polyglot/text-headline interface declared
in wit/polyglot.wit: the third stage of the chain Rust -> C++ -> Python ->
JavaScript. It is called from C++ (cpp/text_report.cpp) and calls JavaScript
(js/text_format.js) through the text-format interface.

Debugging: in VS Code, start "Debug Rust -> C++ -> Python -> JavaScript with
all debuggers (polyglot-chain)" and set breakpoints here as usual (see
wasm_debugger.py). LLDB cannot stop in Python code.
"""

import wasm_debugger
from wit.exports.demo.polyglot import text_headline
from wit.imports.demo.polyglot import text_format


def reverse_words(text: str) -> str:
    words = text.split()
    words.reverse()
    return " ".join(words)


@text_headline.guest
@wasm_debugger.debuggable
class TextHeadline:
    def headline(self, text: str) -> str:
        reversed_text = reverse_words(text)
        title = text_format.title_case(reversed_text)  # JavaScript
        short = text_format.acronym(text)  # JavaScript
        result = f"{title} ({short})"
        return result
