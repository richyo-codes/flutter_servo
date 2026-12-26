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

Run `tools/desktop_session_probe.cpp` against a built desktop library to test
the ABI, offline HTML pixels, navigation, resize, input acceptance and shutdown.
Platform probes remain responsible for wake delivery, UI interaction and GPU
presentation. The common probe does not load Flutter or test its texture registry.
