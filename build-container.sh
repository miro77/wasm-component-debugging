#!/usr/bin/env bash
# Build a minimal container image of the threads demo, threads-demo:
#
#   ./build-container.sh [image]       default image: threads-demo:latest
#   docker run --rm threads-demo a b   arguments go to the demo
#
# The image has no base image and holds two files, about 9 MB in all:
#
# - wasmtime, built from source with only what running a precompiled
#   WASI 0.3 component needs: no compiler (Cranelift), no GC, no WASI
#   extensions beyond the CLI, linked statically. Built once, into
#   target/container/wasmtime-min, in about 5 minutes.
# - the demo, compiled ahead of time to machine code for any x86-64 CPU.
#
# A precompiled component loads only in the wasmtime version that compiled
# it, so the full wasmtime that compiles it (WASMTIME, default: wasmtime on
# PATH) must have the version of the one in the image, WASMTIME_VERSION.
set -euo pipefail
cd "$(dirname "$0")"
# rustup's cargo, also where ~/.cargo/bin is not on PATH (a VS Code task
# started from the desktop, for example).
command -v cargo >/dev/null || PATH="$HOME/.cargo/bin:$PATH"

image="${1:-threads-demo:latest}"
WASMTIME="${WASMTIME:-$(command -v wasmtime)}"
WASMTIME_VERSION="${WASMTIME_VERSION:-50.0.1}"
ctx=target/container
min="$ctx/wasmtime-min-$WASMTIME_VERSION"

if ! "$WASMTIME" --version | grep -q "^wasmtime $WASMTIME_VERSION "; then
  echo "$WASMTIME is not wasmtime $WASMTIME_VERSION: set WASMTIME or WASMTIME_VERSION" >&2
  exit 1
fi

# Run-only wasmtime. crt-static links glibc into the binary; --target keeps
# that flag away from build scripts and proc macros.
if [ ! -x "$min/bin/wasmtime" ]; then
  CARGO_PROFILE_RELEASE_OPT_LEVEL=s \
  CARGO_PROFILE_RELEASE_LTO=fat \
  CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1 \
  CARGO_PROFILE_RELEASE_PANIC=abort \
  CARGO_PROFILE_RELEASE_STRIP=true \
  RUSTFLAGS="-C target-feature=+crt-static" \
  cargo install wasmtime-cli --version "=$WASMTIME_VERSION" --locked \
    --no-default-features --features run,component-model-async,disable-logging \
    --target x86_64-unknown-linux-gnu --root "$min"
fi

cargo build --release --bin threads-demo

rm -rf "$ctx/image"
mkdir -p "$ctx/image"
cp container/Dockerfile "$min/bin/wasmtime" "$ctx/image/"
# --target without CPU flags: code for any x86-64 CPU, not only this one.
# The run-only wasmtime lacks GC, shared-memory threads and exceptions, and
# refuses a component compiled with them enabled. The demo uses none of them.
"$WASMTIME" compile --target x86_64-unknown-linux-gnu \
  -W component-model-threading,gc-support=n,threads=n,exceptions=n \
  target/wasm32-wasip3/release/threads-demo.wasm -o "$ctx/image/threads-demo.cwasm"

docker build -t "$image" "$ctx/image"
echo "built $image: docker run --rm $image"
