#!/usr/bin/env bash
# Install the tools this project needs, where its scripts look for them.
#
#   ./setup.sh           install what is missing, then report
#   ./setup.sh --check   only report what is there and what is missing
#
# Installs, for the current user and without sudo (each skipped if present):
#   Rust 1.100.1 + wasm32-wasip3   rustup (installed first if missing)
#   wasi-sdk 35.0                  ~/wasi-component-tools/, and the link
#                                  wasi-sdk in the project folder
#   wasmtime 52.0.0-rc.1           ~/wasmtime-v52.0.0-rc.1-x86_64-linux/
#                                  (debug-server.sh), and ~/.local/bin/wasmtime
#                                  if no wasmtime is on PATH (cargo run)
#   wit-bindgen 0.64.1, wac 0.12.1 ~/wasi-component-tools/  (polyglot demos)
#   componentize-py 0.26.0         ~/wasi-component-tools/componentize-py/ (venv)
#   componentize-js 0.25.0         ~/wasi-component-tools/js/ (npm)
#   VS Code extensions             from .vscode/extensions.json, if `code` exists
#
# Only checks, because they need sudo or are a choice of the machine: Docker
# (container image, shim build, k3s images), k3s with kubectl, python3 with
# venv (componentize-py), node with npm (componentize-js). What needs a
# missing one is skipped with a note.
#
# Downloads are checked against the SHA-256 sums below. Linux x86-64 only.
# The places are the defaults of the scripts; the variables there
# (WASMTIME, WIT_BINDGEN, WAC, COMPONENTIZE_PY, COMPONENTIZE_JS, WASI_SDK)
# point them elsewhere.
set -euo pipefail
cd "$(dirname "$0")"

check_only=false
case "${1:-}" in
  "") ;;
  --check) check_only=true ;;
  *) echo "usage: setup.sh [--check]" >&2; exit 2 ;;
esac

tools="$HOME/wasi-component-tools"
rust="$(sed -n 's/^channel *= *"\(.*\)"$/\1/p' rust-toolchain.toml)"

wasi_sdk_dir="$tools/wasi-sdk-35.0-x86_64-linux"
wasi_sdk_url=https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-35/wasi-sdk-35.0-x86_64-linux.tar.gz
wasi_sdk_sha=92848e3c1e3ba924d88489232ab916af7e7ff143ae9dd5f0e437ee0ba4e88d72

wasmtime_dir="$HOME/wasmtime-v52.0.0-rc.1-x86_64-linux"
wasmtime_url=https://github.com/bytecodealliance/wasmtime/releases/download/v52.0.0-rc.1/wasmtime-v52.0.0-rc.1-x86_64-linux.tar.xz
wasmtime_sha=16a60e72907a0fa57d5dd5f0ef8fd1ad18b9eac87630576f0ec906d1c7e73680

wit_bindgen="$tools/wit-bindgen-0.64.1"
wit_bindgen_url=https://github.com/bytecodealliance/wit-bindgen/releases/download/v0.64.1/wit-bindgen-0.64.1-x86_64-linux.tar.gz
wit_bindgen_sha=89a947e25c2d5916e58c5d26a9e5c1e075844c5002644b1c37cf81be62a2558f

wac="$tools/wac-0.12.1"
wac_url=https://github.com/bytecodealliance/wac/releases/download/v0.12.1/wac-cli-x86_64-unknown-linux-musl
wac_sha=44413a0362da713548f4d7e60aa83fc1b8053edfaaf62ddbcff3f26e6c4be308

componentize_py="$tools/componentize-py/bin/componentize-py"
componentize_js="$tools/js/node_modules/.bin/componentize-js"

missing=()  # what is still missing at the end
ok() { printf '  ok       %s\n' "$*"; }
miss() { printf '  missing  %s\n' "$*"; missing+=("$1"); }
step() { printf '  install  %s\n' "$*"; }
have() { command -v "$1" >/dev/null; }

if [ "$(uname -sm)" != "Linux x86_64" ]; then
  echo "error: setup.sh downloads Linux x86-64 binaries; this is $(uname -sm)" >&2
  exit 1
fi

# Download $1 to $2 and check its SHA-256 against $3.
fetch() {
  curl -fsSL --retry 3 -o "$2" "$1"
  echo "$3  $2" | sha256sum --check --quiet - ||
    { echo "error: checksum mismatch for $1" >&2; rm -f "$2"; exit 1; }
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Rust"
have rustup || PATH="$HOME/.cargo/bin:$PATH"
if ! have rustup; then
  if $check_only; then miss rustup "(https://rustup.rs)"; else
    step "rustup"
    curl -fsSL --proto '=https' --tlsv1.2 https://sh.rustup.rs |
      sh -s -- -y --quiet --default-toolchain none
    PATH="$HOME/.cargo/bin:$PATH"
  fi
fi
if have rustup; then
  if rustup target list --installed --toolchain "$rust" 2>/dev/null | grep -qx wasm32-wasip3; then
    ok "Rust $rust with wasm32-wasip3"
  elif $check_only; then miss "Rust $rust with wasm32-wasip3"; else
    step "Rust $rust with wasm32-wasip3"
    rustup toolchain install "$rust" --profile minimal --target wasm32-wasip3
  fi
fi

echo "wasi-sdk"
if [ -x "$wasi_sdk_dir/bin/clang" ]; then ok "$wasi_sdk_dir"
elif $check_only; then miss "wasi-sdk 35.0" "($wasi_sdk_dir)"; else
  step "wasi-sdk 35.0 -> $wasi_sdk_dir"
  mkdir -p "$tools"
  fetch "$wasi_sdk_url" "$tmp/wasi-sdk.tar.gz" "$wasi_sdk_sha"
  tar xzf "$tmp/wasi-sdk.tar.gz" -C "$tools"
fi
# The link that .cargo/config.toml and build-polyglot.sh use. An existing
# link or folder is left as it is: it may point at another wasi-sdk.
if [ -e wasi-sdk ]; then ok "link wasi-sdk -> $(readlink wasi-sdk || echo 'a folder')"
elif [ -L wasi-sdk ]; then miss "link wasi-sdk (it points at $(readlink wasi-sdk), which does not exist)"
elif $check_only; then miss "link wasi-sdk"; else
  step "link wasi-sdk -> $wasi_sdk_dir"
  ln -s "$wasi_sdk_dir" wasi-sdk
fi

echo "wasmtime"
if [ -x "$wasmtime_dir/wasmtime" ]; then ok "$wasmtime_dir"
elif $check_only; then miss "wasmtime 52.0.0-rc.1" "($wasmtime_dir)"; else
  step "wasmtime 52.0.0-rc.1 -> $wasmtime_dir"
  fetch "$wasmtime_url" "$tmp/wasmtime.tar.xz" "$wasmtime_sha"
  tar xJf "$tmp/wasmtime.tar.xz" -C "$HOME"
fi
# cargo run uses the wasmtime on PATH (runner in .cargo/config.toml).
if have wasmtime; then ok "wasmtime on PATH: $(wasmtime --version)"
elif $check_only; then miss "wasmtime on PATH"; else
  step "link ~/.local/bin/wasmtime -> $wasmtime_dir/wasmtime"
  mkdir -p "$HOME/.local/bin"
  ln -s "$wasmtime_dir/wasmtime" "$HOME/.local/bin/wasmtime"
  case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *)
    echo "  note     ~/.local/bin is not on PATH: add it, or cargo run does not find wasmtime" ;;
  esac
fi

echo "Polyglot tools"
if [ -x "$wit_bindgen" ]; then ok "$wit_bindgen"
elif $check_only; then miss "wit-bindgen 0.64.1" "($wit_bindgen)"; else
  step "wit-bindgen 0.64.1 -> $wit_bindgen"
  mkdir -p "$tools"
  fetch "$wit_bindgen_url" "$tmp/wit-bindgen.tar.gz" "$wit_bindgen_sha"
  tar xzf "$tmp/wit-bindgen.tar.gz" -C "$tmp"
  install -m 755 "$tmp/wit-bindgen-0.64.1-x86_64-linux/wit-bindgen" "$wit_bindgen"
fi
if [ -x "$wac" ]; then ok "$wac"
elif $check_only; then miss "wac 0.12.1" "($wac)"; else
  step "wac 0.12.1 -> $wac"
  mkdir -p "$tools"
  fetch "$wac_url" "$tmp/wac" "$wac_sha"
  install -m 755 "$tmp/wac" "$wac"
fi
if [ -x "$componentize_py" ]; then ok "$componentize_py"
elif ! python3 -c 'import venv, ensurepip' 2>/dev/null; then
  miss "componentize-py 0.26.0" "(needs python3 with venv: apt install python3-venv)"
elif $check_only; then miss "componentize-py 0.26.0" "($componentize_py)"; else
  step "componentize-py 0.26.0 -> $tools/componentize-py"
  python3 -m venv "$tools/componentize-py"
  "$tools/componentize-py/bin/pip" install --quiet componentize-py==0.26.0
fi
if [ -x "$componentize_js" ]; then ok "$componentize_js"
elif ! have npm; then
  miss "componentize-js 0.25.0" "(needs node with npm)"
elif $check_only; then miss "componentize-js 0.25.0" "($componentize_js)"; else
  step "componentize-js 0.25.0 -> $tools/js"
  mkdir -p "$tools/js"
  npm install --prefix "$tools/js" --silent --no-fund --no-audit \
    @bytecodealliance/componentize-js@0.25.0
fi

echo "VS Code extensions"
if ! have code; then
  echo "  skipped  no \`code\` on PATH: install the extensions in .vscode/extensions.json by hand"
else
  installed="$(code --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]')"
  for ext in $(grep -oE '"[a-z0-9-]+\.[a-z0-9-]+"' .vscode/extensions.json | tr -d '"'); do
    if grep -qx "$ext" <<<"$installed"; then ok "$ext"
    elif $check_only; then miss "$ext"; else
      step "$ext"
      code --install-extension "$ext" >/dev/null
    fi
  done
fi
# StarlingMonkey Debugger 0.2.1 does not tell VS Code that it can evaluate
# hovers, so hovering a JavaScript variable shows only its type, never its
# value. One line in its debug adapter turns that on (original kept as
# extension.js.orig). An extension update undoes it: run setup.sh again.
for dir in "$HOME"/.vscode/extensions "$HOME"/.vscode-server/extensions; do
  js="$dir/bytecodealliance.starlingmonkey-debugger-0.2.1/dist/extension.js"
  [ -f "$js" ] || continue
  name="StarlingMonkey Debugger hover patch ($dir)"
  anchor='^      supportsBreakpointLocationsRequest: true$'
  if grep -q 'supportsEvaluateForHovers: true' "$js"; then ok "$name"
  elif [ "$(grep -c "$anchor" "$js")" != 1 ]; then
    echo "  skipped  $name: extension.js is not as expected, not patched"
  elif $check_only; then miss "$name"; else
    step "$name"
    cp "$js" "$js.orig"
    sed -i "s/$anchor/&,\n      supportsEvaluateForHovers: true/" "$js"
  fi
done

echo "System tools (not installed by this script)"
for t in docker kubectl k3s; do
  if have "$t"; then ok "$t"; else miss "$t"; fi
done
echo "  (Docker: container image, shim build, k3s images. k3s and kubectl:"
echo "  running and debugging in Kubernetes, see README.md.)"

if [ "${#missing[@]}" -gt 0 ]; then
  echo "Missing: ${missing[*]}"
  $check_only && exit 1
  exit 0
fi
echo "Everything is there."
