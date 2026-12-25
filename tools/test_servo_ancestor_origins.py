#!/usr/bin/env python3
"""Check ancestor-origin semantics through a real Servo session and local HTTP."""

import argparse
import ctypes
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import sys
import threading
import time
from urllib.parse import parse_qs, urlencode, urlsplit


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_GET(self):
        query = parse_qs(urlsplit(self.path).query)
        token = query.get("token", [""])[0]
        report = ("parent.postMessage({token:" + json.dumps(token) +
                  ",origins:Array.from(location.ancestorOrigins)}, '*');")
        if urlsplit(self.path).path == "/child":
            if "slow" in query:
                time.sleep(0.2)
            nested = query.get("nested", [""])[0]
            script = (
                "addEventListener('message', e => parent.postMessage(e.data, '*'));"
                f"const f = document.createElement('iframe'); f.src={json.dumps(nested)};"
                "document.body.append(f);"
                if nested else
                report
            )
        else:
            mode = query.get("mode", ["same"])[0]
            first, second = self.server.origins
            child = second if mode in ("cross", "nested", "masked", "cross-policy",
                                       "sandbox", "superseded", "detached") else first
            if mode == "nested":
                child += "/child?" + urlencode({
                    "token": token,
                    "nested": first + "/child?" + urlencode({"token": token}),
                })
            else:
                child += "/child?" + urlencode({"token": token})
            policy = "no-referrer" if mode == "masked" else ""
            if mode in ("same-policy", "cross-policy"):
                policy = "same-origin"
            script = (
                "addEventListener('message', e => {"
                f"if(e.data.token !== {json.dumps(token)}) return;"
                "console.log('ANCESTORS:' + JSON.stringify(e.data.origins));"
                "});"
                "const f = document.createElement('iframe');"
                f"f.referrerPolicy={json.dumps(policy)};"
                f"f.src={json.dumps(child)}; document.body.append(f);"
            )
            if mode == "sandbox":
                script = script.replace("f.referrerPolicy=", "f.sandbox='allow-scripts';f.referrerPolicy=")
            if mode in ("srcdoc", "blank"):
                if mode == "srcdoc":
                    script = script.replace(f"f.src={json.dumps(child)};",
                                            "f.srcdoc=" + json.dumps("<script>" + report + "</script>") + ";")
                else:
                    script = script.replace(f"f.src={json.dumps(child)};",
                                            "f.onload=()=>f.contentWindow.eval(" + json.dumps(report) + ");")
            if mode in ("superseded", "detached"):
                script = script.replace(f"f.src={json.dumps(child)};",
                                        f"f.src={json.dumps(child + '&slow=1')};")
                action = (f"f.src={json.dumps(child)};" if mode == "superseded" else
                          "f.remove();const g=document.createElement('iframe');"
                          f"g.src={json.dumps(child)};document.body.append(g);")
                script += "setTimeout(()=>{" + action + "},30);"
            if mode in ("removed", "navigated"):
                transition = "f.remove();"
                if mode == "navigated":
                    transition = (
                        "f.onload=null;await new Promise(resolve => {"
                        "addEventListener('message', e => {"
                        f"if(e.origin === {json.dumps(second)}) resolve();"
                        "});"
                        f"f.src={json.dumps(second + '/child')};"
                        "});"
                    )
                script = (
                    "const f = document.createElement('iframe');"
                    "f.onload=async()=>{const loc=f.contentWindow.location;"
                    "const before=Array.from(loc.ancestorOrigins);"
                    f"{transition}"
                    "console.log('ANCESTORS:'+JSON.stringify({before,"
                    "after:Array.from(loc.ancestorOrigins)}));};"
                    "f.src='about:blank';document.body.append(f);"
                )
        script = script.replace("</script", "<\\/script")
        body = ("<!doctype html><meta charset=utf-8><body><script>" + script +
                "</script></body>").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            # The cancellation cases deliberately abandon in-flight responses.
            pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--worker", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    if not args.worker:
        # A Servo script thread can panic without changing the host exit code.
        run = subprocess.run(
            [sys.executable, __file__, "--worker", str(args.library),
             "--rounds", str(args.rounds)], stderr=subprocess.PIPE,
        )
        sys.stderr.buffer.write(run.stderr)
        if b"Must always have ancestor origins initialized" in run.stderr:
            raise SystemExit("Location.ancestorOrigins initialization panic")
        if b"panicked at" in run.stderr or b"assertion failed" in run.stderr:
            raise SystemExit("Native panic or assertion during ancestor-origin checks")
        raise SystemExit(run.returncode)
    servers = [ThreadingHTTPServer(("127.0.0.1", 0), Handler) for _ in range(2)]
    origins = [f"http://127.0.0.1:{server.server_port}" for server in servers]
    for server in servers:
        server.origins = origins
        threading.Thread(target=server.serve_forever, daemon=True).start()

    library = ctypes.CDLL(str(args.library.resolve()))

    def bind(name, result, *types):
        function = getattr(library, "flutter_servo_" + name)
        function.restype = result
        function.argtypes = types
        return function

    pointer, string = ctypes.c_void_p, ctypes.c_char_p
    new = bind("session_new", pointer, string, string, string)
    free = bind("session_free", None, pointer)
    load = bind("session_set_url", ctypes.c_bool, pointer, string)
    render = bind("session_render_rgba", ctypes.c_bool, pointer,
                  ctypes.c_uint32, ctypes.c_uint32, pointer, ctypes.c_size_t)
    take = bind("session_take_control_event", pointer, pointer)
    release = bind("control_event_free", None, pointer)
    respond = bind("session_control_response", ctypes.c_bool, pointer, string)
    progress = bind("session_load_progress", ctypes.c_uint8, pointer)
    session = new(None, None, None)
    if not session:
        raise RuntimeError("session creation failed")
    pixels = ctypes.create_string_buffer(480 * 300 * 4)
    expected = {
        "same": [origins[0]],
        "cross": [origins[0]],
        "nested": [origins[1], origins[0]],
        "masked": ["null"],
        "same-policy": [origins[0]],
        "cross-policy": ["null"],
        "sandbox": [origins[0]],
        "srcdoc": [origins[0]],
        "blank": [origins[0]],
        "superseded": [origins[0]],
        "detached": [origins[0]],
        "removed": {"before": [origins[0]], "after": []},
        "navigated": {"before": [origins[0]], "after": []},
    }
    try:
        if not respond(session, b'{"type":"enableConsole","enabled":true}'):
            raise RuntimeError("console enable failed")
        for round_number in range(1, args.rounds + 1):
            for mode, wanted in expected.items():
                query = urlencode({"mode": mode, "token": f"{round_number}-{mode}"})
                if not load(session, (origins[0] + "/?" + query).encode()):
                    raise RuntimeError("navigation rejected")
                deadline = time.monotonic() + 10
                found = False
                while time.monotonic() < deadline and not found:
                    render(session, 480, 300, pixels, len(pixels))
                    while event := take(session):
                        try:
                            message = json.loads(ctypes.string_at(event))
                        finally:
                            release(event)
                        if message.get("type") != "console":
                            continue
                        text = message.get("text", "")
                        if text.startswith("ANCESTORS:"):
                            actual = json.loads(text.removeprefix("ANCESTORS:"))
                            if actual != wanted:
                                raise AssertionError(f"{mode}: {actual!r} != {wanted!r}")
                            found = True
                    time.sleep(0.01)
                if not found:
                    raise AssertionError(f"{mode}: no result within 10 seconds")
                deadline = time.monotonic() + 5
                while progress(session) != 2 and time.monotonic() < deadline:
                    render(session, 480, 300, pixels, len(pixels))
                    if progress(session) == 3:
                        raise AssertionError(f"{mode}: page crashed")
                    time.sleep(0.01)
                if progress(session) != 2:
                    raise AssertionError(f"{mode}: parent load never completed")
                print(f"PASS round={round_number} mode={mode}", flush=True)
    finally:
        free(session)
        for server in servers:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
