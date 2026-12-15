#!/usr/bin/env bash
# Build the mixed-language demos. Their interfaces are in wit/polyglot.wit.
#
#   ./build-polyglot.sh        Rust + C++               -> target/polyglot/polyglot.wasm
#   ./build-polyglot.sh py     Rust + C++ + Python      -> target/polyglot/polyglot-py.wasm
#   ./build-polyglot.sh js     Rust + C++ + JavaScript  -> target/polyglot/polyglot-js.wasm
#   ./build-polyglot.sh chain  Rust -> C++ -> Python -> JavaScript
#                                                       -> target/polyglot/polyglot-chain.wasm
#
# In the first three, the Rust program calls every other component itself.
# In the chain, each component calls the next one.
set -euo pipefail
cd "$(dirname "$0")"
# rustup's cargo, also where ~/.cargo/bin is not on PATH (a VS Code task
# started from the desktop, for example).
command -v cargo >/dev/null || PATH="$HOME/.cargo/bin:$PATH"

WASI_SDK="${WASI_SDK:-wasi-sdk}"  # the link in the project folder, see .cargo/config.toml
# The wit-bindgen (0.24) and wac (0.6) on PATH predate WASI 0.3.
WIT_BINDGEN="${WIT_BINDGEN:-$HOME/wasi-component-tools/wit-bindgen-0.64.1}"
WAC="${WAC:-$HOME/wasi-component-tools/wac-0.12.1}"
COMPONENTIZE_PY="${COMPONENTIZE_PY:-$HOME/wasi-component-tools/componentize-py/bin/componentize-py}"
COMPONENTIZE_JS="${COMPONENTIZE_JS:-$HOME/wasi-component-tools/js/node_modules/.bin/componentize-js}"
out=target/polyglot

case "${1:-}" in
  "") app=polyglot ;;
  py) app=polyglot-py ;;
  js) app=polyglot-js ;;
  chain) app=polyglot-chain ;;
  *) echo "usage: build-polyglot.sh [py | js | chain]" >&2; exit 2 ;;
esac

# C++ component from cpp/<source>.cpp for <world>, written to <output>.wasm.
# -g -O0 keeps it debuggable.
build_cpp() { # <source> <world> <output>
  local gen="${2//-/_}"
  "$WIT_BINDGEN" cpp wit --world "$2" --out-dir "$out/gen" >/dev/null
  "$WASI_SDK/bin/wasm32-wasip3-clang++" -std=c++20 -g -O0 -fno-exceptions \
    -mexec-model=reactor -I "$out/gen" \
    "cpp/$1.cpp" "$out/gen/$gen.cpp" "$out/gen/${gen}_component_type.o" \
    -o "$out/$3.wasm"
}

# Python component from python/<module>.py for <world>, written to
# <output>.wasm: the CPython interpreter plus the Python sources, packaged by
# componentize-py.
build_python() { # <module> <world> <output>
  # WASI 0.2 by default: both Python debuggers (python/wasm_debugger.py and
  # pdb) block while they wait for input, and a WASI 0.3 component must not
  # block inside a synchronous export. PY_TARGET=wasm32-wasip3 builds an
  # all-0.3 program in which Python cannot be debugged.
  local target="${PY_TARGET:-wasm32-wasip2}"
  # Rebuild only when the inputs changed. Two builds are never byte-identical,
  # and wasmtime recompiles the whole program for any change, which delays the
  # debug server by about 10 s.
  local key
  key="$target $(cat python/*.py wit/*.wit | sha256sum | cut -d' ' -f1)"
  if [ ! -f "$out/$3.wasm" ] || [ "$(cat "$out/$3.key" 2>/dev/null)" != "$key" ]; then
    "$COMPONENTIZE_PY" -q -d wit -w "$2" componentize "$1" \
      -p python --target "$target" -o "$out/$3.wasm"
    python_editor_bindings
    echo "$key" > "$out/$3.key"
  fi
}

# The component builds generate their bindings internally. This copy is only
# for the editor (python.analysis.extraPaths in .vscode/settings.json). It is
# made for a world with the imports and exports of both Python components, so
# that one `wit` package serves python/text_tools.py and
# python/text_headline.py.
python_editor_bindings() {
  rm -rf "$out/python-bindings" "$out/python-bindings-wit"
  cp -r wit "$out/python-bindings-wit"
  cat > "$out/python-bindings-wit/editor.wit" <<'EOF'
package demo:polyglot;

world python-editor {
    import text-format;
    export text-tools;
    export text-headline;
}
EOF
  "$COMPONENTIZE_PY" -q -d "$out/python-bindings-wit" -w python-editor \
    bindings "$out/python-bindings"
  rm -rf "$out/python-bindings-wit"
}

# JavaScript component (js/text_format.js), written to text-format.wasm: the
# StarlingMonkey engine plus the script, packaged by componentize-js. It is a
# WASI 0.2 component.
build_js() {
  # The engine names the script by its path relative to the directory
  # componentize-js runs in, and VS Code's StarlingMonkey debugger looks a
  # breakpoint up by its path relative to the workspace folder. The two have
  # to agree, so the VS Code build tasks pass their workspace folder here.
  JS_SOURCE_ROOT="${JS_SOURCE_ROOT:-$PWD}"
  local key
  key="$JS_SOURCE_ROOT $(cat js/*.js wit/*.wit wit/deps/*/*.wit | sha256sum | cut -d' ' -f1)"
  if [ ! -f "$out/text-format.wasm" ] || [ "$(cat "$out/text-format.key" 2>/dev/null)" != "$key" ]; then
    # --enable-script-debugging lets a debugger attach when DEBUGGER_PORT is
    # set at run time. Without that variable the program runs as usual.
    # The engine's HTTP support is disabled because `wasmtime run` does not
    # provide wasi:http unless it is started with `-S http`.
    (cd "$JS_SOURCE_ROOT" && "$COMPONENTIZE_JS" "$OLDPWD/js/text_format.js" \
      --wit "$OLDPWD/wit" --world-name text-format-lib \
      --disable http fetch-event \
      --runtime-args "--enable-script-debugging" -o "$OLDPWD/$out/text-format.wasm")
    echo "$key" > "$out/text-format.key"
  fi
}

# 1. Rust program (src/bin/$app.rs). It imports the other components'
#    interfaces, so it cannot run alone.
cargo build --bin "$app"
mkdir -p "$out/gen"

# 2. The other components.
if [ "$app" = polyglot-chain ]; then
  build_cpp text_report text-report-lib text-report
  build_python text_headline text-headline-lib text-headline
  build_js
  # Each component imports what the next one exports, so they are put
  # together from the end of the chain: JavaScript into Python, that into
  # C++, and in step 3 that into Rust.
  "$WAC" plug "$out/text-headline.wasm" --plug "$out/text-format.wasm" \
    -o "$out/chain-py-js.wasm"
  "$WAC" plug "$out/text-report.wasm" --plug "$out/chain-py-js.wasm" \
    -o "$out/chain-cpp-py-js.wasm"
  plugs=(--plug "$out/chain-cpp-py-js.wasm")
else
  build_cpp text_stats text-stats-lib text-stats
  # Without the corrected debug server (debugger/build.sh), LLDB can only
  # read the variables of the component that is plugged first, so the C++
  # component stays first.
  plugs=(--plug "$out/text-stats.wasm")
  if [ "$app" = polyglot-py ]; then
    build_python text_tools text-tools-lib text-tools
    plugs+=(--plug "$out/text-tools.wasm")
  fi
  if [ "$app" = polyglot-js ]; then
    build_js
    plugs+=(--plug "$out/text-format.wasm")
  fi
fi

# 3. Plug the components' exports into the Rust program's imports.
"$WAC" plug "target/wasm32-wasip3/debug/$app.wasm" "${plugs[@]}" -o "$out/$app.wasm"
echo "built $out/$app.wasm"
