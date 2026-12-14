#!/usr/bin/env bash
# Run the threads demo as a pod in k3s, with the patched runwasi shim, and
# print its output.
#
#   ./k8s/run.sh
#
# Builds the demo (release), puts its .wasm alone into the image
# threads-demo-wasm, imports that into the containerd of k3s (sudo), starts
# the pod from k8s/threads-demo.yaml, waits until it has ended and prints
# its log. The pod is deleted first if it is left from an earlier run, and
# kept afterwards so that you can look at it with kubectl.
#
# Needs Docker, kubectl, and the shim installed on the node (see "Run in
# Kubernetes (k3s)" in README.md).
set -euo pipefail
cd "$(dirname "$0")/.."
# rustup's cargo, also where ~/.cargo/bin is not on PATH (a VS Code task
# started from the desktop, for example).
command -v cargo >/dev/null || PATH="$HOME/.cargo/bin:$PATH"

kubectl get runtimeclass wasmtime >/dev/null ||
  { echo "error: RuntimeClass wasmtime is missing: install the shim, see README.md" >&2; exit 1; }

cargo build --release --bin threads-demo
docker build --quiet -t threads-demo-wasm -f - target/wasm32-wasip3/release >/dev/null <<'EOF'
FROM scratch
COPY threads-demo.wasm /
ENTRYPOINT ["/threads-demo.wasm"]
EOF
echo "importing threads-demo-wasm into k3s (sudo) ..."
docker save threads-demo-wasm | sudo k3s ctr images import - >/dev/null

kubectl delete -f k8s/threads-demo.yaml --ignore-not-found --wait >/dev/null
kubectl apply -f k8s/threads-demo.yaml >/dev/null
# A pod with restartPolicy Never ends in phase Succeeded or Failed.
for _ in $(seq 120); do
  phase="$(kubectl get pod threads-demo-wasm -o jsonpath='{.status.phase}')"
  case "$phase" in Succeeded | Failed) break ;; esac
  sleep 1
done

kubectl logs threads-demo-wasm
code="$(kubectl get pod threads-demo-wasm \
  -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}')"
echo "pod threads-demo-wasm: $phase, exit code ${code:-?}"
[ "$phase" = Succeeded ]
