# macOS native probes

Headless probes for the flutter_servo macOS dylib
(`librust_lib_flutter_servo.dylib`). They drive the Servo engine through the
public C ABI without a Flutter host, so the engine can be validated on
machines where Flutter's Metal requirement cannot be met — e.g. GPU-less VMs
or headless CI. See `docs/macos.md` for the feasibility findings these
probes established.

## Probes

| File | Question it answers |
| --- | --- |
| `dylib_probe.c` | Does the dylib load (`dlopen` with `RTLD_NOW`) and export all 29 `flutter_servo_*` symbols? |
| `gl_probe.m` | Does this machine provide Metal and/or OpenGL (CGL)? Is Servo rendering hardware-gated here? |
| `session_probe.c` | Full headless session: create → load HTML → paint → export RGBA → pixel-verify → re-navigate → resize → query state → input events → teardown. Exits non-zero on any failure. |

`session_probe` is the macOS counterpart of `tools/native_session_probe.cc`
(the Linux/GTK probe); it needs no GTK/epoxy because macOS's software GL
fallback works without a WindowServer connection.

## Build and run

```sh
# Build the dylib (from packages/flutter_servo/rust).
cargo build --features servo-engine

DYLIB="$PWD/target/debug/librust_lib_flutter_servo.dylib"

clang -O0 -o /tmp/dylib_probe tools/macos/dylib_probe.c
clang -fobjc-arc -framework Cocoa -framework OpenGL -framework Metal \
  -o /tmp/gl_probe tools/macos/gl_probe.m
clang -O0 -o /tmp/session_probe tools/macos/session_probe.c

/tmp/dylib_probe "$DYLIB"
/tmp/gl_probe
/tmp/session_probe "$DYLIB"
```

## Interpreting results

- `GL_RENDERER: Apple Software Renderer` + GL 4.1: software fallback (no GPU
  required). Pixel-accurate but slow — fine for correctness probes.
- `MTLCreateSystemDefaultDevice: nil`: no Metal device. Flutter's UI cannot
  present on such a machine (the engine hard-checks for Metal at
  `FlutterView` init), but Servo itself is unaffected — that separation is
  exactly what these probes demonstrate.
- A `session_probe` pixel-phase FAIL with a working GL context would indicate
  a real regression in the macOS rendering path.