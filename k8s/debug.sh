#!/usr/bin/env bash
# Debug the threads demo in k3s: run it as a pod under the debug server of
# the patched runwasi shim and forward the debug port to this machine.
#
#   ./k8s/debug.sh        build, import, start the pod, forward 127.0.0.1:1234
#   ./k8s/debug.sh stop   delete the pod (which also ends the forwarding)
#
# Then attach with VS Code ("Debug threads demo in k3s"), or by hand:
#   lldb -o 'process connect --plugin wasm connect://127.0.0.1:1234'
#
# Builds the demo with debug info, puts its .wasm alone into the image
# threads-demo-wasm-debug and imports that into the containerd of k3s
# (sudo; skipped when the image has not changed since the last import).
# Then starts the pod from k8s/threads-demo-debug.yaml, waits until the
# debug server listens and runs kubectl port-forward in the foreground; it
# ends when the program has ended.
#
# Needs Docker, kubectl, and the shim from shim/build.sh installed on the
# node (see "Debug in k3s" in README.md).
set -euo pipefail
cd "$(dirname "$0")/.."
# rustup's cargo, also where ~/.cargo/bin is not on PATH (a VS Code task
# started from the desktop, for example).
command -v cargo >/dev/null || PATH="$HOME/.cargo/bin:$PATH"
pod=threads-demo-wasm-debug
image=threads-demo-wasm-debug
port=1234

if [ "${1:-}" = stop ]; then
  kubectl delete pod "$pod" --ignore-not-found --wait=false
  exit 0
fi

kubectl get runtimeclass wasmtime >/dev/null ||
  { echo "error: RuntimeClass wasmtime is missing: install the shim, see README.md" >&2; exit 1; }

cargo build --bin threads-demo
docker build --quiet -t "$image" -f - target/wasm32-wasip3/debug >/dev/null <<'DOCKERFILE'
FROM scratch
COPY threads-demo.wasm /
ENTRYPOINT ["/threads-demo.wasm"]
DOCKERFILE

# Import only what k3s does not have yet: sudo asks for a password.
id="$(docker image inspect -f '{{.Id}}' "$image")"
stamp="target/k8s/$image.imported"
if [ "$(cat "$stamp" 2>/dev/null)" != "$id" ]; then
  echo "importing $image into k3s (sudo) ..."
  docker save "$image" | sudo k3s ctr images import - >/dev/null
  mkdir -p target/k8s
  echo "$id" >"$stamp"
fi

kubectl delete pod "$pod" --ignore-not-found --wait >/dev/null
kubectl apply -f k8s/threads-demo-debug.yaml >/dev/null
echo "waiting for the debug server in pod $pod ..."
for _ in $(seq 120); do
  kubectl logs "$pod" 2>/dev/null | grep -q 'Debugger listening on' && break
  phase="$(kubectl get pod "$pod" -o jsonpath='{.status.phase}')"
  if [ "$phase" = Failed ] || [ "$phase" = Succeeded ]; then
    kubectl logs "$pod" >&2 || true
    echo "error: pod $pod ended ($phase) before its debug server listened" >&2
    exit 1
  fi
  sleep 1
done
# Prints "Forwarding from 127.0.0.1:1234", which the VS Code task waits for.
exec kubectl port-forward "pod/$pod" "$port:$port"
