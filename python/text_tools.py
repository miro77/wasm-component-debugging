"""Python implementation of the demo:polyglot/text-tools interface declared in
wit/polyglot.wit. componentize-py generates the `wit` bindings package at build
time (see build-polyglot.sh).

Debugging: LLDB cannot stop in Python code. Two ways to debug this file:

- In VS Code, start "Debug Rust + C++ + Python with Python debugger
  (polyglot-py)" and set breakpoints here as usual (see wasm_debugger.py).
- With pdb: uncomment the import below, put `pdb.set_trace()` where you want
  to stop and rebuild. The (Pdb) prompt appears in the terminal that runs
  wasmtime.
"""

# import pdb

import wasm_debugger
from wit.exports.demo.polyglot import text_tools

VOWELS = "aeiou"


def is_vowel(ch: str) -> bool:
    return ch.lower() in VOWELS


@text_tools.guest
@wasm_debugger.debuggable
class TextTools:
    def reverse_words(self, text: str) -> str:
        words = text.split()
        words.reverse()
        result = " ".join(words)
        return result

    def count_vowels(self, text: str) -> int:
        count = 0
        for ch in text:
            if is_vowel(ch):
                count += 1
        return count
