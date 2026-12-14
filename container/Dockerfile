# The threads demo (threads-demo) in an image without a base image: a static,
# run-only wasmtime and the demo compiled ahead of time. build-container.sh
# puts both into the build context.
FROM scratch
COPY wasmtime threads-demo.cwasm /
ENTRYPOINT ["/wasmtime", "run", "--allow-precompiled", "-W", "component-model-threading", "/threads-demo.cwasm"]
