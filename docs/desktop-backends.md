# Desktop plugin conventions

Linux, Windows and macOS share the `flutter_servo` method channel. Use the same
lowerCamelCase method names, argument order, result types and error codes on
all platforms. A policy-protected load must fail if policy is unavailable;
never retry it as an unrestricted load.

- Rust owns the session and exports `flutter_servo_*` C symbols. Add signatures
  and their wire names once in `native/servo_api.h`. Check optional exports
  before calling them. Resolve all functions from the same runtime.
- Shared C++ code uses the `flutter_servo` namespace, snake_case filenames,
  PascalCase types and methods, and snake_case C ABI fields. Keep public
  platform entry points in their framework's native convention.
- Use `FlutterServoPlugin` for registration and channel dispatch, `ServoTexture`
  for presentation, and `ServoApi` for function pointers. Keep library lookup,
  event loops and texture registration in platform adapters.
- Check viewport sizes and zoom with `native/desktop_frame.h`. Publish completed
  frames only. A pending paint is not an export failure. Keep the acquired
  frame alive across resize and teardown; `native/frame_mailbox.h` supports
  independent publisher and reader ownership.
- Unregister wake callbacks before destroying callback state. Release Rust
  frames through `frame_free` and control strings through `control_event_free`.
  Keep the module mapped while any callback can still run.

## Test coverage

The shared frame test checks ABI symbol requirements, viewport limits, CPU
fallback and frame ownership under concurrent publication. The session probe
uses a real library: it verifies red pixels, clicks the document and checks
for magenta, then navigates to blue and resizes. It does not load Flutter.

```sh
c++ -std=c++17 -pthread packages/flutter_servo/native/test/desktop_frame_test.cpp -o /tmp/desktop_frame_test
/tmp/desktop_frame_test
c++ -std=c++17 tools/desktop_session_probe.cpp -ldl -o /tmp/desktop_session_probe
xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1 /tmp/desktop_session_probe "$PWD/packages/flutter_servo/rust/target/debug/librust_lib_flutter_servo.so"
```

Platform tests cover the parts the common probe cannot exercise:

- Linux: `bash tools/test_linux_texture.sh packages/flutter_servo/example/linux/flutter/ephemeral gtk3` after a GTK3 build. Add `--gl` with a display or under `xvfb-run -a` to verify pixel order and texture deletion in a real GDK GL context alongside the mocked tests.
- Windows: `windows/test/servo_texture_test.cpp` checks CPU buffer releases out of order after resize and teardown. The browser workflow also runs `windows/test/dxgi_frame_test.cpp` on two WARP devices to check keyed mutex handoff, frame ownership and vertical orientation. Neither test checks [on-screen presentation](windows.md#frame-delivery).
- macOS: `bash tools/test_macos_texture.sh` uses the SDK at `FLUTTER_ROOT` after `flutter precache --macos`. It compiles the plugin and checks BGRA conversion, row padding, rejected frames and retained Core Video buffers without building Servo.

The **macOS Servo** workflow runs lightweight tests on relevant PRs and
pushes to `main`. Version tags and manual runs with `build_servo` build a Flutter host and
probe the packaged framework. This checks packaging, not on-screen presentation;
follow the [macOS smoke test](macos.md) to verify the UI.
