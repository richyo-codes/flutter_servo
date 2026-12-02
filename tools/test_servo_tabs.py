"""Check that switching the displayed Servo WebView preserves its live DOM."""

import ctypes as c
import sys
import time


def main(path):
    lib = c.CDLL(path)

    def bind(name, result, *args):
        function = getattr(lib, "flutter_servo_session_" + name)
        function.argtypes, function.restype = args, result
        return function

    p, b, s = c.c_void_p, c.c_bool, c.c_char_p
    new = bind("new", p, s, s, s)
    free = bind("free", None, p)
    select = bind("select_tab", b, p, c.c_uint64, b)
    load = bind("set_html", b, p, s)
    render = bind("render_rgba", b, p, c.c_uint32, c.c_uint32, p, c.c_size_t)
    button = bind("notify_mouse_button", b, p, c.c_int32, c.c_int32, c.c_uint8, b)
    session = new(None, None, None)
    assert session
    pixels = c.create_string_buffer(128 * 128 * 4)

    def expect(rgb):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if render(session, 128, 128, pixels, len(pixels)) and pixels[:3] == rgb:
                return
            time.sleep(0.02)
        raise AssertionError(f"expected {rgb!r}, last pixel {pixels[:3]!r}")

    try:
        assert load(session, b"""<body style="background:red" onclick="this.style.background='lime'">""")
        expect(bytes.fromhex("ff0000"))
        assert button(session, 16, 16, 0, True)
        assert button(session, 16, 16, 0, False)
        expect(bytes.fromhex("00ff00"))
        assert select(session, 1, False)
        assert load(session, b'<body style="background:blue">')
        expect(bytes.fromhex("0000ff"))
        assert select(session, 0, True)
        expect(bytes.fromhex("00ff00"))
    finally:
        free(session)


if __name__ == "__main__":
    main(sys.argv[1])
