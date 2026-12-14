#!/usr/bin/env bash
# Build the containerd shim of runwasi for wasmtime with
# wasip3-threading.patch applied.
#
#   ./shim/build.sh      -> target/shim/containerd-shim-wasmtime-v1
#
# Why: the released shim (runwasi containerd-shim-wasmtime v0.6.1) embeds
# wasmtime 36 and runs WASI 0.2 components only. The threads demo is a
# WASI 0.3 component that needs component-model threading, which wasmtime
# leaves off by default. With the patch the shim embeds wasmtime 50, enables
# WASI 0.3 and threading, and runs a component's `wasi:cli/run@0.3` export,
# falling back to WASI 0.2. With it, an image that holds only the demo's
# .wasm runs under containerd and in Kubernetes (RuntimeClass).
#
# The result is a static binary (musl) for x86-64 Linux nodes. containerd
# finds it by its name on PATH: io.containerd.wasmtime.v1.
#
# Needs git, Docker and network access. The build runs in a container
# (shim/Dockerfile.build); cargo's download cache is kept in target/shim.
#
# To work on the patch, keep the sources:
#   SHIM_SRC=<dir> ./shim/build.sh
# clones and patches into <dir> the first time, and builds whatever is in
# <dir> after that. Then write your changes back to the patch with:
#   git -C <dir> diff > shim/wasip3-threading.patch
set -euo pipefail
cd "$(dirname "$0")/.."

# runwasi main as of 2026-06-12, the day containerd-shim-wasmtime v0.6.1 was
# released (its tag is a different commit, 5a8fc8e).
RUNWASI_COMMIT=f1401719a3e981956ced9cd685abb2a49190bd1c
patch="$PWD/shim/wasip3-threading.patch"
out="$PWD/target/shim"
image=runwasi-shim-build

if [ -n "${SHIM_SRC:-}" ]; then
  src="$(realpath -m "$SHIM_SRC")"
else
  src="$(mktemp -d)"
  trap 'rm -rf "$src"' EXIT
fi

if [ ! -d "$src/.git" ]; then
  echo "cloning runwasi ${RUNWASI_COMMIT:0:8} ..."
  git init --quiet "$src"
  git -C "$src" fetch --quiet --depth 1 https://github.com/containerd/runwasi "$RUNWASI_COMMIT"
  git -C "$src" checkout --quiet FETCH_HEAD
  if ! git -C "$src" apply "$patch"; then
    echo "error: shim/wasip3-threading.patch does not apply to runwasi $RUNWASI_COMMIT" >&2
    rm -rf "$src"  # so that a later run does not build the unpatched sources
    exit 1
  fi
fi

docker build --quiet -t "$image" -f shim/Dockerfile.build shim >/dev/null
mkdir -p "$out/cargo-home"
# Runs as the calling user so that the files it writes are not owned by root.
# Rootless Docker maps container root to the calling user already, and a
# --user there would map to a subordinate uid that cannot read $src.
# RUSTUP_TOOLCHAIN: the image's Rust, not the one rust-toolchain.toml names.
user_args=(--user "$(id -u):$(id -g)")
if docker info --format '{{.SecurityOptions}}' 2>/dev/null | grep -q rootless; then
  user_args=()
fi
docker run --rm "${user_args[@]}" \
  -v "$src:/src" -v "$out:/out" -w /src \
  -e CARGO_HOME=/out/cargo-home -e CARGO_TARGET_DIR=/out/build \
  -e RUSTUP_TOOLCHAIN=1.100 \
  "$image" cargo build --release --locked -p containerd-shim-wasmtime
cp "$out/build/release/containerd-shim-wasmtime-v1" "$out/"
echo "built target/shim/containerd-shim-wasmtime-v1"
