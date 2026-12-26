#!/usr/bin/env python3
"""Exercise the native accessibility bridge against a real Servo document."""

import base64
import ctypes
import json
from pathlib import Path
import sys
import tempfile
import time


def main(library_path):
    library_path = Path(library_path).resolve()
    angle = []
    if sys.platform == "win32":
        # Surfman calls LoadLibraryA("libEGL.dll") later. Keep the exact
        # bundled ANGLE pair loaded so that lookup works inside python.exe.
        for name in ("libGLESv2.dll", "libEGL.dll"):
            dll = library_path.with_name(name)
            try:
                angle.append(ctypes.WinDLL(str(dll)))
            except OSError as error:
                raise RuntimeError(f"Could not preload bundled ANGLE DLL: {dll}") from error
    library = ctypes.CDLL(str(library_path))

    def bind(name, result, *args):
        function = getattr(library, f"flutter_servo_{name}")
        function.restype = result
        function.argtypes = args
        return function

    pointer = ctypes.c_void_p
    string = ctypes.c_char_p
    boolean = ctypes.c_bool
    dimension = ctypes.c_uint32
    new = bind("session_new", pointer, string, string, string)
    free = bind("session_free", None, pointer)
    load = bind("session_set_html", boolean, pointer, string)
    render = bind("session_render_rgba", boolean, pointer, dimension, dimension,
                  pointer, ctypes.c_size_t)
    take_event = bind("session_take_control_event", pointer, pointer)
    free_event = bind("control_event_free", None, pointer)
    respond = bind("session_control_response", boolean, pointer, string)
    button = bind("session_notify_mouse_button", boolean, pointer,
                  ctypes.c_int32, ctypes.c_int32, ctypes.c_uint8, boolean)

    session = new(None, None, None)
    if not session:
        raise RuntimeError("Servo session creation failed")
    pixels = ctypes.create_string_buffer(480 * 300 * 4)

    def send(**event):
        return respond(session, json.dumps(event).encode())

    def click_painted_control(rgb, description, *, click=True):
        # Accessibility updates can precede the compositor's new scene. Click
        # once, only after this fixture (not its predecessor) paints the target.
        x, y = 400, 40
        offset = (480 * y + x) * 4
        deadline = time.monotonic() + 15
        last = None
        while time.monotonic() < deadline:
            if render(session, 480, 300, pixels, len(pixels)):
                last = pixels[offset:offset + 3]
                if last == rgb:
                    if not click:
                        return
                    assert button(session, x, y, 0, True)
                    assert button(session, x, y, 0, False)
                    return
            time.sleep(0.02)
        raise AssertionError(f"{description} never painted at {(x, y)}: last RGB {last!r}")

    def wait_for(predicate, description, event_type="accessibilityTree"):
        deadline = time.monotonic() + 15
        last_nodes = None
        while time.monotonic() < deadline:
            render(session, 480, 300, pixels, len(pixels))
            while event := take_event(session):
                try:
                    message = json.loads(ctypes.string_at(event))
                finally:
                    free_event(event)
                if event_type is None or message["type"] == event_type:
                    last_nodes = message["nodes"] if event_type == "accessibilityTree" else message
                    found = predicate(last_nodes)
                    if found is not None:
                        return found
            time.sleep(0.02)
        raise AssertionError(f"No matching accessibility update for {description}: {last_nodes}")

    try:
        if "--console" in sys.argv:
            assert send(type="enableConsole", enabled=True)
            assert load(session, b"<title>Console</title><script>console.log('ready')</script>")

            def expect_console(*messages):
                # The evaluation callback may precede the console delegate.
                pending = set(messages)

                def collect(event):
                    assert event["tab"] == 0
                    for level, text in messages:
                        if event["level"] == level and text in event["text"]:
                            pending.discard((level, text))
                    return True if not pending else None

                wait_for(collect, str(messages), "console")

            expect_console(("log", "ready"))
            assert not send(type="evaluateConsole", tab=1, script="1+1")
            assert send(type="evaluateConsole", tab=0,
                        script="console.warn('careful'); console.error('oops'); 6*7")
            expect_console(("warn", "careful"), ("error", "oops"), ("result", "42"))
            assert send(type="evaluateConsole", tab=0, script="throw new Error('test exception')")
            expect_console(("error", "test exception"))
            assert send(type="evaluateConsole", tab=0, script="alert('Hello'); 123")
            dialog = wait_for(lambda e: e, "console alert", "scriptDialog")
            assert dialog["kind"] == "alert" and dialog["message"] == "Hello"
            assert send(type="scriptDialog", id=dialog["id"], accept=True, value="")
            expect_console(("result", "123"))
            assert send(type="enableConsole", enabled=False)
            assert not send(type="evaluateConsole", tab=0, script="1+1")
            print("Servo developer console passed")
        if "--before-unload" in sys.argv:
            assert send(type="confirmUnload", enabled=True)
            assert load(session, b"""
              <button style="background:#246822;position:fixed;inset:0;appearance:none"
                onclick="window.onbeforeunload = e => { e.preventDefault(); e.returnValue='stay'; };
                  document.title='Edited'; this.onclick=()=>location.href='data:text/html,%3Ctitle%3EDestination%3C/title%3E'">Edit</button>
            """)
            click_painted_control(bytes.fromhex("246822"), "edit button")
            wait_for(lambda e: e if e["title"] == "Edited" else None, "user edit", "title")
            switch = bind("session_select_tab", boolean, pointer, ctypes.c_uint64, boolean)
            click_painted_control(bytes.fromhex("246822"), "navigation button")
            stale = wait_for(lambda e: e, "pending prompt", "beforeUnload")
            assert switch(session, 1, False)
            assert switch(session, 0, True)
            assert not send(type="beforeUnload", id=stale["id"], leave=True)
            for leave in (False, True):
                click_painted_control(bytes.fromhex("246822"), "navigation button")
                prompt = wait_for(lambda e: e, "leave confirmation", "beforeUnload")
                assert not send(type="beforeUnload", id=prompt["id"] + 1, leave=True)
                assert send(type="beforeUnload", id=prompt["id"], leave=leave)
                assert not send(type="beforeUnload", id=prompt["id"], leave=True)
            wait_for(lambda e: e if e["title"] == "Destination" else None, "approved navigation", "title")
            assert send(type="confirmUnload", enabled=False)
            print("Servo stay, leave and stale decision rejection passed")
        if "--page-metadata" in sys.argv:
            move = bind("session_notify_mouse_move", boolean, pointer,
                        ctypes.c_int32, ctypes.c_int32)
            assert load(session, b"""
                <script>
                  let count = 0;
                  window.onfocus = () => document.title = 'focus-' + (++count);
                  window.onblur = () => document.title = 'blur';
                </script>
                <link rel="icon" href="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=">
                <a style="position:absolute;inset:0 auto auto 0;width:200px;height:100px"
                   href="https://example.org/target">Hover me</a>
            """)
            icon = wait_for(lambda e: e.get("png"), "page icon", "favicon")
            assert base64.b64decode(icon).startswith(b"\x89PNG")
            assert move(session, 50, 30)
            wait_for(lambda e: True if e.get("text") == "https://example.org/target" else None,
                     "link destination", "statusText")
            assert move(session, 300, 250)
            wait_for(lambda e: True if not e.get("text") else None,
                     "link exit", "statusText")
            print("Servo favicon and link preview passed")
            focus = bind("session_focus_webview", boolean, pointer)
            select = bind("session_select_tab", boolean, pointer, ctypes.c_uint64, boolean)
            assert focus(session)
            wait_for(lambda e: True if e.get("title") == "focus-1" else None,
                     "initial keyboard focus", "title")
            assert select(session, 1, False)
            wait_for(lambda e: True, "second tab creation", "statusText")
            assert select(session, 0, True)
            wait_for(lambda e: True if e.get("title") == "focus-2" else None,
                     "restored keyboard focus", "title")
            print("Servo tab focus restoration passed")
            assert not send(type="closeBackgroundTab", id=0)
            assert select(session, 2, False)
            assert send(type="closeBackgroundTab", id=0)
            assert not send(type="closeBackgroundTab", id=0)
            assert not send(type="closeBackgroundTab", id=2)
            print("Servo background tab close passed")
            return
        assert send(type="accessibilityEnabled", enabled=True)
        assert load(session, b"""
            <h1>Accessibility probe</h1>
            <a href="data:text/html,%3Cp%3EActivated%3C/p%3E">Launch test</a>
        """)

        def initial_page(nodes):
            if not any(node["role"] == "Heading" and node["label"] == "Accessibility probe"
                       for node in nodes):
                return None
            return next((node for node in nodes if node["role"] == "Link"
                         and node["label"] == "Launch test" and node["clickable"]), None)

        link = wait_for(initial_page, "the heading and link")

        def activate_link():
            # Focus changes can queue a new tree behind the navigation request.
            # Like Flutter, consume the updated snapshot before retrying a stale action.
            nonlocal link
            if not send(type="accessibilityAction", id=link["id"], action="Click"):
                link = wait_for(initial_page, "the updated link after focus changed")
                assert send(type="accessibilityAction", id=link["id"], action="Click")

        policy = "--navigation-policy" in sys.argv[2:]
        if policy:
            assert send(type="requireNavigationPolicy")
            assert send(type="accessibilityAction", id=link["id"], action="Click")
            denied = wait_for(lambda e: e, "first navigation decision", "navigationRequest")
            assert denied["url"].startswith("data:text/html,")
            assert send(type="navigationDecision", id=denied["id"], allow=False)
            assert not send(type="navigationDecision", id=denied["id"], allow=True)
            activate_link()
            stalled = wait_for(lambda e: e, "unanswered navigation decision", "navigationRequest")
            # Simulate a stalled host; no frame pump or control poll during the pause.
            time.sleep(5.2)
            assert not send(type="navigationDecision", id=stalled["id"], allow=True)
        activate_link()
        if policy:
            allowed = wait_for(lambda e: e, "second navigation decision", "navigationRequest")
            assert allowed["id"] != denied["id"]
            assert allowed["id"] != stalled["id"]
            assert send(type="navigationDecision", id=allowed["id"], allow=True)
        wait_for(lambda nodes: next((node for node in nodes if node["value"] == "Activated"), None),
                 "the destination document after link activation")
        assert not send(type="accessibilityAction", id=link["id"], action="Click")
        assert send(type="accessibilityEnabled", enabled=False)
        wait_for(lambda nodes: True if not nodes else None, "the cleared tree")
        assert not send(type="accessibilityAction", id=link["id"], action="Click")
        print("Servo accessibility heading, action dispatch, and deactivation passed")
        if "--popup" in sys.argv[2:]:
            assert send(type="accessibilityEnabled", enabled=True)
            assert load(session, b"""
              <button style="appearance:none;background:#267351;position:fixed; inset:0; width:100%;height:100%"
                onclick="document.title = window.open('about:blank') === null
                    ? 'popup denied' : 'popup created'">Request popup</button>
            """)
            wait_for(lambda nodes: next((n for n in nodes if n["value"] == "Request popup"), None),
                     "the popup button")
            click_painted_control(bytes.fromhex("267351"), "popup button")
            seen = set()

            def popup_result(message):
                if message["type"] == "popupBlocked":
                    seen.add("host")
                if message["type"] == "title":
                    assert message["title"] != "popup created"
                    if message["title"] == "popup denied":
                        seen.add("page")
                return True if seen == {"host", "page"} else None

            wait_for(popup_result, "blocked popup notification and null window handle", None)
            print("Servo popup denied in the page and reported to the host")
        if "--script-dialogs" in sys.argv[2:]:
            for kind, code, accept, expected in [
                ("alert", "alert('Message');'acknowledged'", True, '"acknowledged"'),
                ("confirm", "confirm('Message')", False, "false"),
                ("prompt", "prompt('Message', 'Default')", True, '"Typed"'),
            ]:
                assert load(session, f"""
                  <script>
                    setTimeout(() => {{ document.title = JSON.stringify(eval({json.dumps(code)})); }}, 0);
                  </script>
                """.encode())
                event = wait_for(lambda e: e, kind, "scriptDialog")
                assert event["kind"] == kind and event["message"] == "Message"
                if kind == "prompt":
                    assert event["default"] == "Default"
                assert not send(type="scriptDialog", id=event["id"] + 1, accept=True)
                assert send(type="scriptDialog", id=event["id"], accept=accept, value="Typed")
                assert not send(type="scriptDialog", id=event["id"], accept=True)
                wait_for(lambda e: True if e["title"] == expected else None, kind, "title")
            print("Servo JavaScript alert, confirm, and prompt replies passed")
        if "--form-controls" in sys.argv or "--single-click-select" in sys.argv:
            move = bind("session_notify_mouse_move", boolean, pointer,
                        ctypes.c_int32, ctypes.c_int32)
            strict = "--single-click-select" in sys.argv
            forms = b"""
              <title>Forms</title>
              <img alt="Hover help" style="position:fixed;inset:0;width:100%;height:100%;background:#123456">
              <select style="position:fixed;left:10px;top:10px;width:220px;height:60px"
                      onchange="document.title=this.value">
                <option>Paper</option>
                <optgroup label="Colors"><option disabled>Red</option><option>Blue</option></optgroup>
              </select>
            """
            # Servo #50239 can dismiss a picker during focus. If the bridge
            # coalesces show and hide, neither event reaches the host.
            if not strict:
                forms += b"""
                  <script>
                    const picker = document.querySelector('select');
                    picker.focus();
                    if (document.activeElement === picker) document.title = 'Picker focused';
                  </script>
                """
            assert load(session, forms)
            if not strict:
                wait_for(lambda e: True if e["title"] == "Picker focused" else None,
                         "select focus", "title")
            click_painted_control(bytes.fromhex("123456"), "tooltip target", click=False)
            assert move(session, 380, 80)
            wait_for(lambda e: e if e.get("text") == "Hover help" else None, "tooltip", "tooltip")
            assert move(session, 30, 35)
            wait_for(lambda e: e if e.get("text") is None else None, "tooltip dismissal", "tooltip")
            assert bind("session_focus_webview", boolean, pointer)(session)
            assert button(session, 30, 35, 0, True)
            assert button(session, 30, 35, 0, False)
            select = wait_for(lambda e: e if e["type"] in ("select", "hideSelect") else None,
                              "grouped select", None)
            assert select["type"] == "select", select
            assert select["selected"] == [0] and select["items"][1]["label"] == "Colors"
            assert select["items"][2]["disabled"]
            assert not send(type="select", id=select["id"], selected=[1])
            assert send(type="select", id=select["id"], selected=[2])
            assert not send(type="select", id=select["id"], selected=[0])
            wait_for(lambda e: e if e["title"] == "Blue" else None, "select change", "title")
            print("Servo tooltip and grouped select passed")
        if "--file-picker" not in sys.argv[2:]:
            return
        assert send(type="accessibilityEnabled", enabled=True)
        assert load(session, b"""
          <input type=file aria-label="Select fixture" style="background:#305796;position:fixed;inset:0;width:100%;height:100%">
          <script>document.querySelector('input').onchange = async e => {
            const f = e.target.files[0];
            document.title = f.name + ':' + await f.text();
          };</script>
        """)
        wait_for(lambda nodes: True if any(n.get("value") == "Choose file" for n in nodes)
                 else None, "the file input")
        click_painted_control(bytes.fromhex("305796"), "file input")
        picker = wait_for(lambda e: e, "the file picker", "filePicker")
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "selected.txt"
            path.write_text("selected contents", encoding="utf-8")
            assert not send(type="filePicker", id=picker["id"] + 1, paths=[str(path)])
            assert send(type="filePicker", id=picker["id"], paths=[str(path)])
            assert not send(type="filePicker", id=picker["id"], paths=[str(path)])
            wait_for(lambda e: True if e.get("title") == "selected.txt:selected contents" else None,
                     "the selected file contents in the page", "title")
        print("Servo file picker selection and one-use reply passed")
    finally:
        free(session)


if __name__ == "__main__":
    main(sys.argv[1])
