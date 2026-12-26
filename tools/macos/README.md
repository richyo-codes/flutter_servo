# macOS native probes

From the repository root, build the source library and run these checks:

```sh
(cd packages/flutter_servo/rust && cargo build --locked --features servo-engine)
DYLIB="$PWD/packages/flutter_servo/rust/target/debug/librust_lib_flutter_servo.dylib"
clang -O0 -o /tmp/dylib_probe tools/macos/dylib_probe.c
clang -fobjc-arc -framework Cocoa -framework OpenGL -framework Metal \
  -o /tmp/gl_probe tools/macos/gl_probe.m
clang++ -std=c++17 tools/desktop_session_probe.cpp -o /tmp/desktop_session_probe
/tmp/dylib_probe "$DYLIB"
/tmp/gl_probe
/tmp/desktop_session_probe "$DYLIB"
```

The symbol audit checks exported names. The graphics probe reports Metal and
OpenGL availability. The [shared session probe](../desktop_session_probe.cpp)
checks actual rendered pixels and session operations without a Flutter host.
Software OpenGL can pass even when Flutter cannot present frames. See
[macOS host validation](../../docs/macos.md) for the separate UI check.
