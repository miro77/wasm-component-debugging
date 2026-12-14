#!/usr/bin/env bash
# Build a minimal container image of the threads demo, threads-demo:
#
#   ./build-container.sh [image]       default image: threads-demo:latest
#   docker run --rm threads-demo a b   arguments go to the demo
#
# The image has no base image. It holds a release build of the demo, a
# stripped wasmtime and the shared libraries wasmtime links to (glibc).
# WASMTIME selects the wasmtime binary, default: wasmtime on PATH. It must be
# a Linux build for the platform of the image.
set -euo pipefail
cd "$(dirname "$0")"

image="${1:-threads-demo:latest}"
WASMTIME="${WASMTIME:-$(command -v wasmtime)}"
ctx=target/container

cargo build --release --bin threads-demo

rm -rf "$ctx"
mkdir -p "$ctx/root"
cp container/Dockerfile "$ctx/"
cp target/wasm32-wasip3/release/threads-demo.wasm "$ctx/root/"
strip -o "$ctx/root/wasmtime" "$WASMTIME"

# Copy every library wasmtime loads, the dynamic loader included, to the
# path it has on this machine.
for lib in $(ldd "$WASMTIME" | grep -o '/[^ ]*'); do
  mkdir -p "$ctx/root$(dirname "$lib")"
  cp -L "$lib" "$ctx/root$lib"
done

docker build -t "$image" "$ctx"
echo "built $image: docker run --rm $image"
