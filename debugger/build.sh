#!/usr/bin/env bash
# Build wasmtime's debug server (its "gdbstub" component) with
# multi-memory.patch applied, for the wasmtime that debug-server.sh uses.
#
#   ./debugger/build.sh      -> debugger/gdbstub-<wasmtime version>.wasm
#
# Why: every component of a program has its own linear memory, and LLDB does
# not say which one an address belongs to. wasmtime's own debug server reads
# all of them from the memory of the first component. In a program composed
# of several components (./build-polyglot.sh) the variables of the other
# components then show "read memory from 0x... failed", or wrong values.
# With the patch the server reads from the memory of the component whose
# frame the debugger is looking at. How it decides is described at the top
# of crates/gdbstub-component/src/route.rs in the patch.
#
# debug-server.sh uses the result when it exists and wasmtime's own debug
# server when it does not. The component only works with the wasmtime version
# it was built for: run this again after changing WASMTIME in debug-server.sh.
#
# Needs git, network access and about 400 MB of temporary disk space: it
# clones the wasmtime sources of that version and builds one crate of them.
# It also installs the Rust target wasm32-wasip2 for the toolchain named in
# rust-toolchain.toml if that is missing.
#
# To work on the patch, keep the sources:
#   GDBSTUB_SRC=<dir> ./debugger/build.sh
# clones and patches into <dir> the first time, and builds whatever is in
# <dir> after that. Then write your changes back to the patch with:
#   git -C <dir> add -N crates/gdbstub-component
#   git -C <dir> diff -- crates/gdbstub-component > debugger/multi-memory.patch
set -euo pipefail
cd "$(dirname "$0")/.."
# rustup's cargo, also where ~/.cargo/bin is not on PATH (a VS Code task
# started from the desktop, for example).
command -v cargo >/dev/null || PATH="$HOME/.cargo/bin:$PATH"

# The wasmtime to build for is the one debug-server.sh uses.
eval "$(grep -m1 '^WASMTIME=' debug-server.sh)"
version="$("$WASMTIME" --version | awk '{print $2}')"
toolchain="$(sed -n 's/^channel *= *"\(.*\)"$/\1/p' rust-toolchain.toml)"
patch="$PWD/debugger/multi-memory.patch"
out="$PWD/debugger/gdbstub-$version.wasm"

if [ -n "${GDBSTUB_SRC:-}" ]; then
  src="$GDBSTUB_SRC"
else
  src="$(mktemp -d)"
  trap 'rm -rf "$src"' EXIT
fi

if [ ! -d "$src/.git" ]; then
  echo "cloning wasmtime v$version ..."
  git clone --quiet --depth 1 --branch "v$version" \
    https://github.com/bytecodealliance/wasmtime "$src"
  if ! git -C "$src" apply "$patch"; then
    echo "error: debugger/multi-memory.patch does not apply to wasmtime $version" >&2
    rm -rf "$src"  # so that a later run does not build the unpatched sources
    exit 1
  fi
fi

rustup target list --installed --toolchain "$toolchain" | grep -qx wasm32-wasip2 ||
  rustup target add wasm32-wasip2 --toolchain "$toolchain"
# The build runs outside this project on purpose: inside it, cargo would also
# read .cargo/config.toml, which is for the wasm32-wasip3 programs.
# --remap-path-prefix keeps the paths of the build machine (home folder with
# the user name, temporary folder) out of the panic messages in the .wasm.
(cd "$src" && RUSTFLAGS="--remap-path-prefix=$src=/wasmtime --remap-path-prefix=$HOME=/home" \
  cargo "+$toolchain" build --release --target wasm32-wasip2 \
  --package wasmtime-internal-gdbstub-component)
cp "$src/target/wasm32-wasip2/release/wasmtime_internal_gdbstub_component.wasm" "$out"
echo "built ${out#"$PWD"/}"
