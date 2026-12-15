# wasm-component-debugging

Source-level debugging of WebAssembly components that run in
[wasmtime](https://wasmtime.dev), from VS Code: breakpoints, stepping, call
stack and variables in Rust, C++, Python and JavaScript, including programs
in which all four languages call each other.

The Rust programs target WASI 0.3 (`wasm32-wasip3`). This is a research
project: it depends on a release candidate of wasmtime and on a patched debug
server, and the tool versions below are the ones it was worked out with.

## Demos

| Demo | Sources | What it shows |
| --- | --- | --- |
| `threads-demo` | `src/bin/threads-demo.rs` | Rust with cooperative threads (`std::thread`) |
| `async-demo` | `src/bin/async-demo.rs` | Rust async: host timers, joined futures, a spawned task, a component-model stream |
| `polyglot` | `src/bin/polyglot.rs`, `cpp/text_stats.cpp` | Rust calls C++ |
| `polyglot-py` | `src/bin/polyglot-py.rs`, `cpp/text_stats.cpp`, `python/text_tools.py` | Rust calls C++ and Python |
| `polyglot-js` | `src/bin/polyglot-js.rs`, `cpp/text_stats.cpp`, `js/text_format.js` | Rust calls C++ and JavaScript |
| `polyglot-chain` | `src/bin/polyglot-chain.rs`, `cpp/text_report.cpp`, `python/text_headline.py`, `js/text_format.js` | Rust calls C++, which calls Python, which calls JavaScript |

In the polyglot demos every language is a component of its own. Their
interfaces are in `wit/polyglot.wit`, and `build-polyglot.sh` composes the
components into one program.

## Requirements

Developed on Linux (WSL2). The scripts need `bash`, `ss` and `pkill`.

`./setup.sh` installs the tools below that are missing, for the current user
and without sudo, into the places in the table, and creates the `wasi-sdk`
link. `./setup.sh --check` only reports what is missing. Docker, k3s,
python3 (with venv, for componentize-py) and node (with npm, for
componentize-js) it only checks; install those yourself.

| Tool | Version | Where the project looks for it | Override |
| --- | --- | --- | --- |
| Rust | 1.100.1 with target `wasm32-wasip3` | `rust-toolchain.toml` (rustup installs it) | |
| wasi-sdk | 35.0 | `wasi-sdk` in the project folder, a link | `WASI_SDK` (polyglot only), and see below |
| wasmtime, to run | 50.0.1 works | `wasmtime` on `PATH` | |
| wasmtime, to debug | 52 or later (52.0.0-rc.1) | `~/wasmtime-v52.0.0-rc.1-x86_64-linux/wasmtime` | `WASMTIME` |
| wit-bindgen CLI | 0.64.1 | `~/wasi-component-tools/wit-bindgen-0.64.1` | `WIT_BINDGEN` |
| wac | 0.12.1 | `~/wasi-component-tools/wac-0.12.1` | `WAC` |
| componentize-py | 0.26.0 | `~/wasi-component-tools/componentize-py/bin/componentize-py` | `COMPONENTIZE_PY` |
| componentize-js | 0.25.0 | `~/wasi-component-tools/js/node_modules/.bin/componentize-js` | `COMPONENTIZE_JS` |

The last four are only needed for the polyglot demos, componentize-py and
componentize-js only for the demos with Python and JavaScript. The container
image and the shim need Docker; running in Kubernetes needs k3s with
`kubectl`, and sudo on the node.

The project finds wasi-sdk through a link named `wasi-sdk` in the project
folder, which is not in git. `./setup.sh` creates it; to use a wasi-sdk of
your own instead, create it yourself:

```sh
ln -s ../wasi-component-tools/wasi-sdk-35.0-x86_64-linux wasi-sdk
```

`.cargo/config.toml` names the linker relative to the project folder through
that link. The comment there explains why the Rust programs link with
wasi-sdk (cooperative threads).

VS Code extensions (also listed in `.vscode/extensions.json`):

- CodeLLDB (`vadimcn.vscode-lldb`) 1.12 or later, for Rust and C++
- Python Debugger (`ms-python.debugpy`), for Python
- StarlingMonkey Debugger (`bytecodealliance.starlingmonkey-debugger`), for JavaScript

StarlingMonkey Debugger 0.2.1 does not offer hover values to VS Code, so
hovering a JavaScript variable while stopped shows only its type
(`text: any`). `./setup.sh` patches one line of the installed extension
(`dist/extension.js`, in `~/.vscode/extensions` or
`~/.vscode-server/extensions`) to turn them on; the original stays next to
it as `extension.js.orig`. Reload the VS Code window afterwards. An update
of the extension undoes the patch: run `./setup.sh` again.

## Build and run

The two Rust-only demos:

```sh
cargo run --bin threads-demo
cargo run --bin async-demo
```

The polyglot demos. A Rust program of these cannot run alone, because it
imports the interfaces of the other components, so `cargo run` does not work
for them:

```sh
./build-polyglot.sh          # Rust + C++               -> target/polyglot/polyglot.wasm
./build-polyglot.sh py       # Rust + C++ + Python      -> target/polyglot/polyglot-py.wasm
./build-polyglot.sh js       # Rust + C++ + JavaScript  -> target/polyglot/polyglot-js.wasm
./build-polyglot.sh chain    # Rust -> C++ -> Python -> JavaScript
                             #                          -> target/polyglot/polyglot-chain.wasm

wasmtime run -W component-model-threading target/polyglot/polyglot-chain.wasm
```

`-W component-model-threading` is required: wasmtime refuses to load the
programs without it. `cargo run` adds it (`runner` in `.cargo/config.toml`).

## Container

`build-container.sh` puts the threads demo (`threads-demo`) into a container
image with no base image and two files: a wasmtime that can only run
precompiled components (6 MB, statically linked) and the demo, compiled ahead
of time to machine code for any x86-64 CPU (470 KB). The image is about
9 MB, 2.75 MB compressed. It is an ordinary Linux image for amd64 hosts and
needs no Wasm support in Docker.

```sh
./build-container.sh                 # image threads-demo:latest; or give a name
docker run --rm threads-demo a b     # arguments go to the demo
```

The first run builds that wasmtime from source with `cargo install`, about
5 minutes, into `target/container`. The demo is compiled by the `wasmtime`
on `PATH`, or `WASMTIME`, which must have the same version, 50.0.1
(`WASMTIME_VERSION` changes it): a precompiled component loads only in the
wasmtime version that compiled it. Debugging does not work in this
container; it does with the wasm-only image below, see
[Debug in k3s](#debug-in-k3s).

### Wasm-only image (containerd shim)

An image can also hold nothing but the demo's `.wasm` (170 kB, 60 kB
compressed). Then wasmtime
comes from the node: containerd runs the image with a shim from
[runwasi](https://github.com/containerd/runwasi), in Kubernetes selected
with a `RuntimeClass`. The released wasmtime shim (v0.6.1) cannot run the
demo: it embeds wasmtime 36 and runs WASI 0.2 components only.
`shim/wasip3-threading.patch` moves it to wasmtime 52, enables WASI 0.3 and
component-model threading, and runs a component's `wasi:cli/run@0.3`
export, with WASI 0.2 as the fallback. When a program traps or panics, the
shim writes the error and the wasm backtrace to the container's stderr, so
`kubectl logs` shows them; with DWARF debug info in the `.wasm` (a debug
build, or `debug = true` in the release profile) the backtrace has source
files and lines. The patch also adds a debug server, see
[Debug in k3s](#debug-in-k3s).

```sh
./shim/build.sh      # -> target/shim/containerd-shim-wasmtime-v1
```

It clones runwasi at a fixed commit, applies the patch and builds in Docker,
so it needs no Rust or libraries on the machine. The result is a static
binary for x86-64 Linux; containerd finds it on `PATH` as runtime
`io.containerd.wasmtime.v1`. Tested in k3s, running and debugging the
threads demo.

### Run in Kubernetes (k3s)

Install the shim on the node and restart k3s, which then finds it on `PATH`
and creates the `RuntimeClass` `wasmtime` by itself:

```sh
sudo install target/shim/containerd-shim-wasmtime-v1 /usr/local/bin/
sudo systemctl restart k3s
kubectl get runtimeclass wasmtime
```

Build the wasm-only image and import it into the containerd of k3s; the
manifest uses `imagePullPolicy: Never`, so no registry is needed:

```sh
cargo build --release --bin threads-demo
docker build -t threads-demo-wasm -f - target/wasm32-wasip3/release <<'EOF'
FROM scratch
COPY threads-demo.wasm /
ENTRYPOINT ["/threads-demo.wasm"]
EOF
docker save threads-demo-wasm | sudo k3s ctr images import -
```

Then run the demo as a pod and read its output:

```sh
kubectl apply -f k8s/threads-demo.yaml
kubectl logs threads-demo-wasm      # ... Grand total: 60 / Done.
kubectl delete -f k8s/threads-demo.yaml
```

`./k8s/run.sh` does the image build, the import and the pod run in one go
and prints the log and the exit code.

The manifests limit CPU and memory and run the program as user `nobody`
with a read-only root filesystem, no capabilities and the runtime's default
seccomp profile. The shim gives a program the container's whole filesystem
and network (as upstream runwasi does), so these container settings are
what limits it, together with the Wasm sandbox.

### Debug in k3s

When the container's environment has `WASMTIME_DEBUG_PORT`, the patched
shim runs the component under wasmtime's debug server, as
`./debug-server.sh` does locally: the gdbstub from `debugger/`, which
`shim/build.sh` builds into the shim. The program waits for LLDB before it
runs any code. The debug server listens on the pod's `127.0.0.1`, and
`kubectl port-forward` brings that port to this machine. Without the
variable the shim runs programs as before.

```sh
./k8s/debug.sh       # debug build, image, import, pod, port-forward to 127.0.0.1:1234
lldb -o 'process connect --plugin wasm connect://127.0.0.1:1234'
./k8s/debug.sh stop  # delete the pod
```

In VS Code the configuration *Debug threads demo in k3s* does all of that
(F5); sudo may ask for a password in its terminal when the image has
changed. The pod runs a debug build of the `.wasm`, whose debug info names
the source files on this machine, so breakpoints in them work.

`docs/runwasi-call-graph.html` (also as PDF) shows how k3s, containerd and
the shim run the demo.

Limits: only a WASI command component, not a precompiled one or a core
module. While the program waits for the debugger the pod does nothing, so
liveness probes would fail; this is for debugging, not for deployments. The
gdbstub must be built for the wasmtime version of the shim
(`SHIM_WASMTIME` in `shim/build.sh`).

## Debug in VS Code

Open the folder, choose a configuration in *Run and Debug* and press F5. Each
configuration builds the program, starts it under wasmtime's debug server and
attaches. The program runs to your first breakpoint.

| Configuration | Breakpoints work in |
| --- | --- |
| Debug threads demo (threads-demo) | Rust |
| Debug threads demo in k3s (threads-demo) | Rust, in a pod (see [Debug in k3s](#debug-in-k3s)) |
| Debug async demo (async-demo) | Rust |
| Debug Rust + C++ demo (polyglot) | Rust, C++ |
| Debug Rust + C++ + Python demo (polyglot-py) | Rust, C++ |
| Debug Rust + C++ + JavaScript demo (polyglot-js) | Rust, C++ |
| Debug Rust -> C++ -> Python -> JavaScript demo (polyglot-chain) | Rust, C++ |
| Debug Rust + C++ + Python with Python debugger (polyglot-py) | Rust, C++, Python |
| Debug Rust + C++ + JavaScript with JavaScript debugger (polyglot-js) | Rust, C++, JavaScript |
| Debug Rust -> C++ -> Python -> JavaScript with all debuggers (polyglot-chain) | Rust, C++, Python, JavaScript |

The last three are compounds: they run two or three debug sessions on the
same program. The Python and the JavaScript session appear when the program
first calls into that language.

Without VS Code, for Rust and C++, with an LLDB that has the Wasm plugin:

```sh
./debug-server.sh threads-demo                     # or a path: target/polyglot/polyglot.wasm
lldb -o 'process connect --plugin wasm connect://127.0.0.1:1234'
```

`./debug-server.sh stop` ends a server that is left on the port.

## How it works

No single debugger covers all four languages, so each language has its own:

| Language | Debugger in VS Code | It talks to | Port |
| --- | --- | --- | --- |
| Rust, C++ | CodeLLDB | wasmtime's debug server (gdbstub) | 1234 |
| Python | Python Debugger, attach | `python/wasm_debugger.py` inside the Python component | 5678 |
| JavaScript | StarlingMonkey Debugger | the StarlingMonkey engine inside the JavaScript component | chosen by the extension |

**Rust and C++.** `debug-server.sh` starts wasmtime with its debug server.
wasmtime waits for a debugger before it executes any guest code. LLDB
connects and reads the DWARF debug information of the Rust and C++ code.

**Several components.** Every component has its own linear memory, and LLDB
does not say which one an address belongs to. wasmtime's own debug server
reads every address from the memory of the first component, so the variables
of the other components show `read memory failed` or wrong values.
`debugger/multi-memory.patch` corrects that: the server reads from the memory
of the component whose frame the debugger is looking at.
`debugger/gdbstub-52.0.0-rc.1.wasm` is that server, built for wasmtime
52.0.0-rc.1, and `debug-server.sh` uses it when it is there.
`debugger/build.sh` builds it again, which is necessary for any other
wasmtime version.

**Python.** LLDB cannot stop in Python code, and debugpy cannot run in a
component because it needs threads. `python/wasm_debugger.py` is a small
debugger that implements the part of the Debug Adapter Protocol that VS Code
uses, on one thread. A class with the decorator `@wasm_debugger.debuggable`
can be debugged. The debugger is off unless the environment variable
`WASM_PY_DEBUG` holds a port number. Alternatively `pdb` works in the
terminal that runs wasmtime (see `python/text_tools.py`).

**JavaScript.** The JavaScript component is built with script debugging
enabled. The StarlingMonkey Debugger extension starts wasmtime itself, with
the command in `.vscode/settings.json`, which goes through `debug-server.sh`
so that LLDB can attach to the same run.
Hovering a variable shows its value with the setup.sh patch (see
Requirements); without it, use the Variables or Watch pane or the Debug
Console.

The details are in the comments of `.vscode/launch.json`,
`.vscode/tasks.json`, `.vscode/settings.json` and the scripts.

## Limitations

- Stepping needs wasmtime 52 or later. In 50.x and 51.x every breakpoint is
  lost after the first single-step.
- *Step Into* on a call from Rust into C++ does not reach the C++ function.
  Set a breakpoint in it instead.
- With several debuggers on one program, the other debuggers show the program
  as running while one has stopped it. Continue in the one that stopped.
- A JavaScript breakpoint that is added after the JavaScript session has
  appeared is only applied at the next stop in JavaScript.
- The choice of the memory for an address (`multi-memory.patch`) is a
  heuristic. LLDB must not cache memory for it, which the launch
  configurations set with `target.process.disable-memory-cache`.
- The Python and JavaScript components are WASI 0.2 components. For Python
  this is because a debugger blocks while it waits for input, and a WASI 0.3
  component must not block inside a synchronous export.
  `PY_TARGET=wasm32-wasip3 ./build-polyglot.sh py` builds an all-0.3 program
  in which Python cannot be debugged.
- With `WASM_PY_DEBUG` set, the first call into Python waits up to 30 s for
  VS Code's Python debugger to connect and continues without it after that.
- The Rust formatters of LLDB, which show a `String` as its text, are off in
  the threads and async demos, because they can hang the Variables view on
  some values there.
- The launch configurations attach to port 1234. `debug-server.sh` stops a
  debug server that is already on its port before it starts a new one, so
  only one program can be debugged at a time. Debugging in k3s forwards the
  same port 1234, so it cannot run next to `debug-server.sh` either.

## Layout

```
src/bin/               threads demo, async demo and the Rust programs of the polyglot demos
cpp/                   C++ components
python/                Python components and wasm_debugger.py
js/                    JavaScript component
wit/polyglot.wit       interfaces and worlds of the polyglot demos
wit/deps/              WASI 0.2.3 definitions for the JavaScript component
setup.sh               installs the tools (see Requirements)
build-polyglot.sh      builds and composes a polyglot demo
build-container.sh     builds a container image of the threads demo
container/Dockerfile   Dockerfile of that image
debug-server.sh        runs a program under wasmtime's debug server
wait-for-port.sh       waits until a debug server listens
debugger/              patch for wasmtime's debug server, its build script and the built server
shim/                  patch for runwasi's containerd shim for wasmtime, its build script
k8s/                   pod manifests and scripts to run and debug the threads demo in k3s
docs/                  how k3s runs the threads demo through the shim (HTML, SVG, PDF)
.vscode/               launch configurations, tasks and settings
.cargo/config.toml     target, linker and runner for wasm32-wasip3
```

## License

Apache License 2.0, see `LICENSE`.

Some parts come from other projects. `debugger/multi-memory.patch` is a
change to wasmtime's debug server, and `debugger/gdbstub-52.0.0-rc.1.wasm` is
built from wasmtime's sources with that patch applied. The WASI definitions
in `wit/deps` are copied from the StarlingMonkey repository. Both projects
are under the Apache License 2.0 with LLVM exceptions.
`shim/wasip3-threading.patch` is a change to runwasi, which is under the
Apache License 2.0; the shim that `shim/build.sh` builds from it contains
that gdbstub.
