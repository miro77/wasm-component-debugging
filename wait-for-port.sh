#!/usr/bin/env bash
# Wait until something listens on a local TCP port.
#
#   ./wait-for-port.sh <port> [timeout in seconds, default 600]
#
# It looks at the list of listening sockets instead of connecting, because
# python/wasm_debugger.py takes the first connection for the debugger.
set -euo pipefail
port="${1:?usage: wait-for-port.sh <port> [timeout seconds]}"
timeout="${2:-600}"

for ((i = 0; i < timeout * 5; i++)); do
  if ss -ltn | grep -q ":$port "; then
    exit 0
  fi
  sleep 0.2
done
echo "error: nothing is listening on port $port after ${timeout}s" >&2
exit 1
