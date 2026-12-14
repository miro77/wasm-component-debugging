#!/usr/bin/env bash
# Run a wasm32-wasip3 binary under wasmtime with a debug server (gdbstub) for
# LLDB. wasmtime waits for a debugger to connect and continue before it
# executes any guest code.
#
#   ./debug-server.sh <bin> [program args...]   e.g. ./debug-server.sh threads-demo
#   ./debug-server.sh <path.wasm> [args...]     e.g. target/polyglot/polyglot.wasm
#   ./debug-server.sh stop                      end a server left on the port
#
# Two ways to add wasmtime options:
#   WASMTIME_OPTS="--dir python::/0" ./debug-server.sh ...
#   ./debug-server.sh -S inherit-network --env NAME=VALUE -- <bin | path.wasm>
# The second form is for the StarlingMonkey debugger extension, which builds
# the command line itself (see .vscode/settings.json).
#
# Then attach with VS Code (F5), or by hand:
#   lldb -o 'process connect --plugin wasm connect://127.0.0.1:1234'
set -euo pipefail

# Stepping needs wasmtime 52 or later: in 50.x and 51.x every breakpoint is
# lost after the first single-step, so `next`/`step` run the program to the end.
WASMTIME="${WASMTIME:-$HOME/wasmtime-v52.0.0-rc.1-x86_64-linux/wasmtime}"
PORT="${WASI_DEBUG_PORT:-1234}"

# Matches both command lines that this script starts wasmtime with.
stop_server() {
  pkill -f "wasmtime run (-g $PORT|-D arg=127\.0\.0\.1:$PORT) " 2>/dev/null || true
}

opts=()
if [[ "${1:-}" == -* ]]; then
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do opts+=("$1"); shift; done
  [ "$#" -gt 0 ] && shift
fi
bin="${1:?usage: debug-server.sh [wasmtime options --] <bin | path.wasm> [args...] | stop}"
shift
if [ "$bin" = stop ]; then
  stop_server
  exit 0
fi

version="$("$WASMTIME" --version | awk '{print $2}')"
if [ "${version%%.*}" -lt 52 ]; then
  echo "error: $WASMTIME is $("$WASMTIME" --version); debugging needs wasmtime 52 or later" >&2
  exit 1
fi

cd "$(dirname "$0")"
case "$bin" in
  */*) wasm="$bin" ;;
  *) wasm="target/wasm32-wasip3/debug/$bin.wasm" ;;
esac
stop_server

# wasmtime's own debug server (-g) reads every variable from the linear memory
# of the first component of a program. In a program composed of several
# components (build-polyglot.sh), variables of the other components then show
# "read memory failed" or wrong values. debugger/build.sh builds a corrected
# debug server for this wasmtime version; use it when it is there.
stub="debugger/gdbstub-$version.wasm"
if [ -f "$stub" ]; then
  debug=(-D "arg=127.0.0.1:$PORT" -D "debugger=$stub")
else
  echo "note: $stub is missing, so wasmtime's own debug server is used." \
    "Run debugger/build.sh to read variables in every component." >&2
  debug=(-g "$PORT")
fi
# shellcheck disable=SC2086  # WASMTIME_OPTS is split into words on purpose
exec "$WASMTIME" run "${debug[@]}" -W component-model-threading ${WASMTIME_OPTS:-} \
  ${opts[@]+"${opts[@]}"} "$wasm" "$@"
