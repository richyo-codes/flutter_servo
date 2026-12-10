"""Check that switching the displayed Servo WebView preserves its live DOM."""

import ctypes as c
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
from threading import Thread
import time


USER_AGENT = "FlutterServoTabProbe/1.0"


class TabPage(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ("/first", "/second"):
            self.send_error(404)
            return
        first = self.path == "/first"
        correct = self.headers.get("User-Agent") == USER_AGENT and (
            first or "tab_probe=shared" in self.headers.get("Cookie", "").split("; ")
        )
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        if first:
            self.send_header("Set-Cookie", "tab_probe=shared; Path=/; HttpOnly")
        self.end_headers()
        color = ("red" if first else "blue") if correct else "black"
        self.wfile.write(f"""<body onclick="this.style.background='lime'"><script>
          document.body.style.background = navigator.userAgent === '{USER_AGENT}'
            ? '{color}' : 'yellow';
        </script>""".encode())


def main(path):
    path = Path(path).resolve()
    if sys.platform == "win32":
        # Keep ANGLE resident for Surfman's LoadLibrary calls.
        angle = [c.WinDLL(str(path.with_name(name)))
                 for name in ("libGLESv2.dll", "libEGL.dll")]
    lib = c.CDLL(str(path))

    def bind(name, result, *args):
        function = getattr(lib, "flutter_servo_session_" + name)
        function.argtypes, function.restype = args, result
        return function

    p, b, s = c.c_void_p, c.c_bool, c.c_char_p
    new = bind("new_with_user_agent", p, s, s, s, s)
    free = bind("free", None, p)
    select = bind("select_tab", b, p, c.c_uint64, b)
    load = bind("set_url", b, p, s)
    render = bind("render_rgba", b, p, c.c_uint32, c.c_uint32, p, c.c_size_t)
    button = bind("notify_mouse_button", b, p, c.c_int32, c.c_int32, c.c_uint8, b)
    session = new(None, None, b"127.0.0.1", USER_AGENT.encode())
    assert session
    pixels = c.create_string_buffer(128 * 128 * 4)

    def expect(rgb):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if render(session, 128, 128, pixels, len(pixels)) and pixels[:3] == rgb:
                return
            time.sleep(0.02)
        raise AssertionError(f"expected {rgb!r}, last pixel {pixels[:3]!r}")

    server = ThreadingHTTPServer(("127.0.0.1", 0), TabPage)
    worker = Thread(target=server.serve_forever, daemon=True)
    worker.start()
    base = f"http://127.0.0.1:{server.server_port}".encode()
    try:
        assert load(session, base + b"/first")
        expect(bytes.fromhex("ff0000"))
        assert button(session, 16, 16, 0, True)
        assert button(session, 16, 16, 0, False)
        expect(bytes.fromhex("00ff00"))
        assert select(session, 1, False)
        assert load(session, base + b"/second")
        expect(bytes.fromhex("0000ff"))
        assert select(session, 0, True)
        expect(bytes.fromhex("00ff00"))
    finally:
        free(session)
        server.shutdown()
        server.server_close()
        worker.join()


if __name__ == "__main__":
    main(sys.argv[1])
