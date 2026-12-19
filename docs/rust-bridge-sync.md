# Troubleshooting Rust bridge bindings

If the app builds but bridge calls fail after a Rust API change, check that
the generated Dart bindings and the loaded native library come from the same
revision. Hot reload cannot replace a loaded native library.

## Rebuild from source

Stop the app. If you configured `prebuilt_native_tag` or
`prebuilt_native_directory`, remove that override while testing local Rust
changes. From the repository root:

```bash
./tools/rebuild_rust_bridge.sh
cd packages/flutter_servo/example
flutter run -d linux
```

Use `flutter run -d windows` on Windows after generating the bindings.
The script regenerates bindings, runs `cargo check`, and refreshes Flutter
dependencies. The Flutter build hook compiles and bundles the Servo library
when you run the app.

## Prevent mismatches

Regenerate [bridge bindings](native-builds.md#bridge-bindings) whenever you
change an exposed Rust function or type. If you use a
[precompiled library](native-builds.md#precompiled-libraries), update the
archive alongside the package instead of regenerating bindings alone.
