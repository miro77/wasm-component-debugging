# The threads demo (threads-demo) in an image without a base image: wasmtime,
# the glibc libraries it links to, and the demo. build-container.sh puts
# these into the build context.
FROM scratch
COPY root/ /
ENTRYPOINT ["/wasmtime", "run", "-W", "component-model-threading", "/threads-demo.wasm"]
