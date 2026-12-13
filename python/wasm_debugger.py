"""A small debugger for Python code that runs inside a WebAssembly component.

debugpy cannot run there because it needs threads. This module implements the
part of the Debug Adapter Protocol that VS Code uses, on one thread and over
one TCP connection, so VS Code's Python debugger can attach with a "connect"
configuration (see .vscode/launch.json).

Usage:

    import wasm_debugger

    @text_tools.guest
    @wasm_debugger.debuggable
    class TextTools: ...

The debugger is off unless the environment variable WASM_PY_DEBUG holds a port
number. With it, the first call into a decorated class listens on
127.0.0.1:<port> and waits for VS Code to connect. The component then needs
network access (wasmtime -S inherit-network) and a WASI 0.2 build, because a
WASI 0.3 component must not block inside a synchronous export.

Supported: line breakpoints with conditions, step over/into/out, pause, call
stack, variables, hover and watch expressions, the debug console, and a stop
on exceptions that leave the component. Only code under the remote roots of
the configuration's pathMappings is debugged.
"""

# Everything is imported here, at build time: the component cannot import
# standard-library modules once it runs.
import bdb
import json
import linecache
import os
import socket
import sys
import time
import tokenize  # noqa: F401  (used by linecache when it reads a source file)
import types

WAIT_SECONDS = 30   # how long the first call waits for VS Code to connect
POLL_SECONDS = 0.1  # how often running code checks for new requests
MAX_REPR = 200

_debugger = None


def debuggable(cls):
    """Class decorator: debug calls to the methods of `cls` when WASM_PY_DEBUG is set."""
    for name, attr in list(vars(cls).items()):
        if isinstance(attr, types.FunctionType) and not name.startswith("__"):
            setattr(cls, name, _wrap(attr))
    return cls


def _wrap(func):
    def call(*args, **kwargs):
        debugger = _get_debugger()
        if debugger is None:
            return func(*args, **kwargs)
        return debugger.run_call(func, args, kwargs)

    call.__name__ = func.__name__
    call.__qualname__ = func.__qualname__
    call.__doc__ = func.__doc__
    return call


def _get_debugger():
    global _debugger
    if _debugger is None:
        port = os.environ.get("WASM_PY_DEBUG")
        if not port:
            return None
        _debugger = _Debugger()
        _debugger.wait_for_client(int(port))
    return None if _debugger.closed else _debugger


def _log(text):
    print(f"[wasm_debugger] {text}", file=sys.stderr, flush=True)


def _repr(value):
    try:
        text = repr(value)
    except Exception as exc:  # a broken __repr__ must not break the debugger
        text = f"<repr failed: {type(exc).__name__}: {exc}>"
    return text if len(text) <= MAX_REPR else text[:MAX_REPR] + "..."


class _Debugger(bdb.Bdb):
    def __init__(self):
        super().__init__()
        self.conn = None
        self.closed = False
        self.buffer = b""
        self.seq = 0
        self.configured = False
        self.mappings = []         # (local root, remote root) from the attach request
        self.break_on_uncaught = True
        self.depth = 0             # > 0 while a debugged call is running
        self.last_poll = 0.0
        self.stopped_frame = None  # the frame execution is stopped in, if any
        self.exception = None      # the exception shown in a post-mortem stop
        self.frame_ids = {}        # frame id -> frame, valid during one stop
        self.var_refs = {}         # variablesReference -> (kind, object, expression)
        self.step_reason = None

    # --- connection ------------------------------------------------------

    def wait_for_client(self, port):
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            server.bind(("127.0.0.1", port))
            server.listen(1)
            server.settimeout(WAIT_SECONDS)
            _log(f"waiting for the Python debugger on 127.0.0.1:{port}")
            self.conn, _ = server.accept()
        except OSError as exc:
            _log(f"no debugger connected ({exc}); continuing without it")
            self.closed = True
            return
        finally:
            server.close()
        while not self.configured and not self.closed:
            self.handle(self.read_message(block=True))
        # VS Code asks for the thread list right after configuring; answer it
        # now instead of at the next stop.
        settle_until = time.monotonic() + 0.3
        while not self.closed and time.monotonic() < settle_until:
            self.poll()
            time.sleep(0.02)
        if not self.closed:
            _log("Python debugger attached")

    def close(self):
        if not self.closed:
            self.closed = True
            try:
                self.conn.close()
            except OSError:
                pass

    def read_message(self, block):
        """Return the next message, or None when there is none (or the connection ended)."""
        while not self.closed:
            header, separator, rest = self.buffer.partition(b"\r\n\r\n")
            if separator:
                length = 0
                for line in header.split(b"\r\n"):
                    name, _, value = line.partition(b":")
                    if name.strip().lower() == b"content-length":
                        length = int(value)
                if len(rest) >= length:
                    self.buffer = rest[length:]
                    return json.loads(rest[:length])
            try:
                self.conn.setblocking(block)
                data = self.conn.recv(65536)
            except BlockingIOError:
                return None
            except OSError:
                data = b""
            if not data:
                self.close()
            self.buffer += data
        return None

    def send(self, kind, **fields):
        if self.closed:
            return
        self.seq += 1
        body = json.dumps({"seq": self.seq, "type": kind, **fields}).encode()
        try:
            self.conn.setblocking(True)
            self.conn.sendall(b"Content-Length: %d\r\n\r\n" % len(body) + body)
        except OSError:
            self.close()

    def respond(self, request, body=None, error=None):
        fields = {"message": error} if error else {}
        self.send("response", request_seq=request["seq"], command=request["command"],
                  success=error is None, body=body or {}, **fields)

    def event(self, name, **body):
        self.send("event", event=name, body=body)

    def handle(self, message):
        """Answer one request. Returns True when execution should resume."""
        if not message or message.get("type") != "request":
            return False
        handler = getattr(self, "on_" + message["command"], None)
        if handler is None:
            self.respond(message, error=f"{message['command']} is not supported")
            return False
        try:
            return bool(handler(message, message.get("arguments") or {}))
        except Exception as exc:
            self.respond(message, error=f"{type(exc).__name__}: {exc}")
            return False

    def poll(self):
        """Answer the requests that arrived while code was running."""
        self.last_poll = time.monotonic()
        while (message := self.read_message(block=False)) is not None:
            self.handle(message)

    # --- paths -----------------------------------------------------------

    def to_remote(self, local):
        for local_root, remote_root in self.mappings:
            if local == local_root or local.startswith(local_root + "/"):
                return remote_root + local[len(local_root):]
        return local

    def to_local(self, remote):
        for local_root, remote_root in self.mappings:
            if remote == remote_root or remote.startswith(remote_root + "/"):
                return local_root + remote[len(remote_root):]
        return remote

    def is_user_code(self, frame):
        if frame.f_globals.get("__name__") == __name__:
            return False
        filename = frame.f_code.co_filename
        return any(filename.startswith(remote + "/") for _, remote in self.mappings)

    # --- running code ----------------------------------------------------

    def run_call(self, func, args, kwargs):
        if self.depth:  # a debugged method called another one
            return func(*args, **kwargs)
        self.depth = 1
        self.reset()
        self.botframe = sys._getframe()
        self._set_stopinfo(self.botframe, None, -1)  # run until a breakpoint
        self.poll()
        sys.settrace(self.trace_dispatch)
        try:
            return func(*args, **kwargs)
        except Exception as exc:
            sys.settrace(None)
            if self.break_on_uncaught and not self.closed:
                self.post_mortem(exc)
            raise
        finally:
            sys.settrace(None)
            self.depth = 0
            self.step_reason = None

    def trace_dispatch(self, frame, event, arg):
        if self.closed:
            sys.settrace(None)
            return None
        if time.monotonic() - self.last_poll > POLL_SECONDS:
            self.poll()
        return super().trace_dispatch(frame, event, arg)

    def stop_here(self, frame):
        return self.is_user_code(frame) and super().stop_here(frame)

    def user_line(self, frame):
        filename = self.canonic(frame.f_code.co_filename)
        if self.get_break(filename, frame.f_lineno):
            reason = "breakpoint"
        else:
            reason = self.step_reason or "step"
        self.stop(frame, reason)

    def post_mortem(self, exc):
        frame = None
        traceback = exc.__traceback__
        while traceback is not None:
            if self.is_user_code(traceback.tb_frame):
                frame = traceback.tb_frame
            traceback = traceback.tb_next
        if frame is not None:
            self.exception = exc
            self.stop(frame, "exception", text=f"{type(exc).__name__}: {exc}")
            self.exception = None

    def stop(self, frame, reason, text=None):
        """Report a stop and serve requests until VS Code resumes execution."""
        self.step_reason = None
        self.stopped_frame = frame
        self.frame_ids = {}
        self.var_refs = {}
        walk = frame
        while walk is not None and walk is not self.botframe:
            if self.is_user_code(walk):
                # Callers entered while nothing was stepping have no local trace
                # function yet; without one, stepping out would not stop in them.
                walk.f_trace = self.trace_dispatch
                self.frame_ids[len(self.frame_ids) + 1] = walk
            walk = walk.f_back
        details = {"text": text, "description": text} if text else {}
        self.event("stopped", reason=reason, threadId=1, allThreadsStopped=True, **details)
        while not self.closed:
            if self.handle(self.read_message(block=True)):
                break
        self.stopped_frame = None
        if self.closed:
            self.clear_all_breaks()
            self.set_continue()

    # --- requests: session -----------------------------------------------

    def on_initialize(self, request, args):
        self.respond(request, {
            "supportsConfigurationDoneRequest": True,
            "supportsConditionalBreakpoints": True,
            "supportsEvaluateForHovers": True,
            "supportsExceptionInfoRequest": True,
            "exceptionBreakpointFilters": [
                {"filter": "uncaught", "label": "Uncaught Exceptions", "default": True},
            ],
        })

    def on_attach(self, request, args):
        for mapping in args.get("pathMappings") or []:
            self.mappings.append((mapping["localRoot"].rstrip("/"),
                                  mapping["remoteRoot"].rstrip("/")))
        self.respond(request)
        self.event("initialized")

    def on_configurationDone(self, request, args):
        self.configured = True
        self.respond(request)

    def on_disconnect(self, request, args):
        self.respond(request)
        self.close()
        return True

    on_terminate = on_disconnect

    def on_threads(self, request, args):
        self.respond(request, {"threads": [{"id": 1, "name": "MainThread"}]})

    # --- requests: breakpoints -------------------------------------------

    def on_setBreakpoints(self, request, args):
        remote = self.canonic(self.to_remote(args.get("source", {}).get("path") or ""))
        if remote in self.breaks:
            self.clear_all_file_breaks(remote)
        results = []
        for wanted in args.get("breakpoints") or []:
            line = wanted["line"]
            error = "not a Python file" if not remote.endswith(".py") else None
            if error is None:
                error = self.set_break(remote, line, cond=wanted.get("condition") or None)
            if error and not linecache.getlines(remote) and remote.endswith(".py"):
                # The source is not readable here (python/ is not mounted), so
                # the line cannot be checked. Set the breakpoint anyway.
                self._add_to_breaks(remote, line)
                bdb.Breakpoint(remote, line, False, wanted.get("condition") or None)
                error = None
            result = {"verified": error is None, "line": line}
            if error:
                result["message"] = error
            results.append(result)
        self.respond(request, {"breakpoints": results})

    def on_setExceptionBreakpoints(self, request, args):
        self.break_on_uncaught = "uncaught" in (args.get("filters") or [])
        self.respond(request)

    def on_setFunctionBreakpoints(self, request, args):
        self.respond(request, {"breakpoints": []})

    # --- requests: execution ---------------------------------------------

    def resume(self, request, body=None):
        if self.stopped_frame is None:
            self.respond(request, error="not stopped")
            return None
        self.respond(request, body)
        return self.stopped_frame

    def on_continue(self, request, args):
        if self.resume(request, {"allThreadsContinued": True}) is None:
            return False
        self.set_continue()
        if self.exception is None:
            sys.settrace(self.trace_dispatch)  # keep answering requests while running
        return True

    def on_next(self, request, args):
        frame = self.resume(request)
        if frame is None:
            return False
        self.step_reason = "step"
        self.set_next(frame)
        return True

    def on_stepIn(self, request, args):
        if self.resume(request) is None:
            return False
        self.step_reason = "step"
        self.set_step()
        return True

    def on_stepOut(self, request, args):
        frame = self.resume(request)
        if frame is None:
            return False
        caller = frame.f_back
        while caller is not None and caller is not self.botframe and not self.is_user_code(caller):
            caller = caller.f_back
        if caller is None or caller is self.botframe:
            self.set_continue()  # no Python caller: run on
            sys.settrace(self.trace_dispatch)
        else:
            self.step_reason = "step"
            self._set_stopinfo(caller, None)
        return True

    def on_pause(self, request, args):
        self.respond(request)
        if self.stopped_frame is None:
            self.step_reason = "pause"
            self.set_step()

    # --- requests: inspection --------------------------------------------

    def on_stackTrace(self, request, args):
        frames = []
        for frame_id, frame in self.frame_ids.items():
            filename = frame.f_code.co_filename
            frames.append({
                "id": frame_id,
                "name": frame.f_code.co_qualname,
                "line": frame.f_lineno,
                "column": 1,
                "source": {"name": os.path.basename(filename), "path": self.to_local(filename)},
            })
        start = args.get("startFrame") or 0
        count = args.get("levels") or len(frames)
        self.respond(request, {"stackFrames": frames[start:start + count],
                               "totalFrames": len(frames)})

    def new_ref(self, kind, value, expression):
        ref = len(self.var_refs) + 1
        self.var_refs[ref] = (kind, value, expression)
        return ref

    def on_scopes(self, request, args):
        frame = self.frame_ids[args["frameId"]]
        self.respond(request, {"scopes": [
            {"name": "Locals", "presentationHint": "locals", "expensive": False,
             "variablesReference": self.new_ref("scope", frame.f_locals, "")},
            {"name": "Globals", "expensive": True,
             "variablesReference": self.new_ref("globals", frame.f_globals, "")},
        ]})

    def children(self, kind, value, expression):
        """Yield (name, value, expression) for the members of a variable."""
        if kind in ("scope", "globals"):
            for name, member in list(value.items()):
                hidden = name.startswith("__") or isinstance(member, types.ModuleType)
                if kind == "scope" or not hidden:
                    yield name, member, name
        elif isinstance(value, dict):
            for key, member in list(value.items()):
                yield _repr(key), member, f"{expression}[{key!r}]"
        elif isinstance(value, (list, tuple)):
            for index, member in enumerate(value):
                yield f"[{index}]", member, f"{expression}[{index}]"
        elif isinstance(value, (set, frozenset)):
            for index, member in enumerate(list(value)):
                yield f"<{index}>", member, None
        else:
            for name, member in list(vars(value).items()):
                yield name, member, f"{expression}.{name}"

    def describe(self, name, value, expression):
        if isinstance(value, (dict, list, tuple, set, frozenset)):
            expandable = len(value) > 0
        else:
            plain = (type, types.ModuleType, types.FunctionType, types.MethodType)
            expandable = bool(getattr(value, "__dict__", None)) and not isinstance(value, plain)
        result = {
            "name": name,
            "value": _repr(value),
            "type": type(value).__name__,
            "variablesReference": self.new_ref("value", value, expression) if expandable else 0,
        }
        if expression:
            result["evaluateName"] = expression
        return result

    def on_variables(self, request, args):
        kind, value, expression = self.var_refs[args["variablesReference"]]
        variables = [self.describe(*child) for child in self.children(kind, value, expression)]
        self.respond(request, {"variables": variables})

    def on_evaluate(self, request, args):
        frame = self.frame_ids.get(args.get("frameId")) or self.stopped_frame
        if frame is None:
            self.respond(request, error="not stopped")
            return
        expression = args["expression"]
        sys.settrace(None)  # do not hit breakpoints in code the expression calls
        try:
            try:
                code = compile(expression, "<debugger>", "eval")
            except SyntaxError:
                if args.get("context") != "repl":
                    raise
                exec(compile(expression, "<debugger>", "exec"), frame.f_globals, frame.f_locals)
                self.respond(request, {"result": "", "variablesReference": 0})
                return
            value = eval(code, frame.f_globals, frame.f_locals)
        finally:
            sys.settrace(self.trace_dispatch)
        described = self.describe("", value, expression)
        self.respond(request, {"result": described["value"], "type": described["type"],
                               "variablesReference": described["variablesReference"]})

    def on_exceptionInfo(self, request, args):
        exc = self.exception
        if exc is None:
            self.respond(request, error="no exception")
            return
        lines = []
        traceback = exc.__traceback__
        while traceback is not None:
            if self.is_user_code(traceback.tb_frame):
                code = traceback.tb_frame.f_code
                lines.append(f'  File "{self.to_local(code.co_filename)}", '
                             f"line {traceback.tb_lineno}, in {code.co_name}")
            traceback = traceback.tb_next
        self.respond(request, {
            "exceptionId": type(exc).__name__,
            "description": str(exc),
            "breakMode": "unhandled",
            "details": {"message": str(exc), "typeName": type(exc).__name__,
                        "stackTrace": "\n".join(lines)},
        })
