# Native Servo Builds

## Dependencies

Servo and its allocator are pinned to [our Servo 0.9.0 fork](https://github.com/richyo-codes/servo/commit/8640f087431b3a8c8078f0415c3a6e070b0f0268)
on `fix/windowproxy-inactive-parent-v0.9.0`. The only change from upstream
v0.9.0 lets the origin lookup return `None` when a child navigation outlives
the active parent pipeline instead of asserting at `windowproxy.rs:1029`.
Revisit this workaround when [Servo #49411](https://github.com/servo/servo/issues/49411)
is resolved. This is distinct from the
[historical Windows ancestor origins panic](investigations/servo-ancestor-origins-panic.md).

Surfman 0.14.0 uses the public [Surfman fork](https://github.com/richyo-codes/surfman)
at commit `0e2cd47b6390eefb6d0ecbb927a34bc03fc0f2cb` from
`fix/no-runtime-env-mutation-v4`. Local Servo or Surfman checkouts and private
SSH credentials are not required; the lockfile records the resolved revisions.

On Linux, the plugin loads Servo into the Flutter process. Opening the first
WebView can happen long after Flutter and GTK have started threads and set up
graphics. A worker thread or Dart isolate still shares the same environment.

In our reproduction of [Surfman #402](https://github.com/servo/surfman/issues/402),
creating one EGL context descriptor with stock Surfman cleared
`LIBGL_ALWAYS_SOFTWARE=1` and set a previously unset `DRI_PRIME` to `1`.
Even if Flutter keeps its existing GPU context, other plugins initializing
graphics later and newly launched child processes can see the changed settings.
On Unix, a lock inside Surfman cannot protect native readers in other libraries
from [concurrent environment writes](https://doc.rust-lang.org/std/env/fn.set_var.html#safety).

The patch skips those writes. It does not force GPU or software rendering.
Set Mesa preferences before launching the app if needed.

## Source Builds

The Flutter build hook normally compiles Servo. To build the Rust library
directly from the repository root:

```bash
cargo build --release --manifest-path packages/flutter_servo/rust/Cargo.toml --features servo-engine
```

## Precompiled Libraries

**Browser CI** uploads optimized Linux x64, Linux ARM64, and Windows x64 libraries and
SHA-256 checksums, then reuses the archives for the browser builds. Look for
the downloads in the run's **Artifacts** section. Run **Servo Native Assets**
manually for a library-only build. A `native-vX.Y.Z` tag publishes all three archives
under GitHub Releases.

Use an archive matching your `flutter_servo` package's native code and ABI.
Check `BUILD_INFO.txt` after extraction and verify the archive against its
`.sha256` file before use. Linux builds use GitHub's `ubuntu-latest` (x64)
and `ubuntu-24.04-arm` (ARM64) runners and
require compatible system libraries. The Windows archive includes the matching ANGLE
DLLs. Flutter still builds the small desktop plugin and application runner.

To download and cache a matching GitHub release at build time, set the tag
in your application's `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    flutter_servo:
      prebuilt_native_tag: native-v0.3.0
```

The hook selects the archive for the target OS and architecture and checks its SHA-256
sidecar before extracting it into Dart's shared hook cache. A requested
download that fails does not silently fall back to a Rust build.

Install the stable package from [pub.dev](https://pub.dev/packages/flutter_servo).
To test an unreleased Git revision, pin its commit and use a compatible native
archive, or leave the tag unset to build from source. The example above is for
`flutter_servo` 0.3.0. Older archives lack the new desktop controls.

For offline builds with an archive you already extracted, use this instead:

```yaml
hooks:
  user_defines:
    flutter_servo:
      prebuilt_native_directory: /absolute/path/to/extracted/archive
```

The hook bundles the libraries without running Cargo. Omit the setting for a
source build. Android and iOS continue using the OS WebView.

The native-assets hook defaults to optimized Rust builds, including when Flutter
is in debug mode. For Rust debugging only, the application's pubspec can override
`hooks.user_defines.flutter_servo.rust_build_mode` to `debug`. Remove that override
before measuring performance or packaging a release.

For profiling an optimized Rust source build, enable line tables in the
application's pubspec. This is off by default to reduce build disk usage.

```yaml
hooks:
  user_defines:
    flutter_servo:
      rust_release_line_tables: true
```

## Bridge Bindings

Generate Rust bridge bindings from the repository root:

```bash
./tools/rebuild_rust_bridge.sh
```

The script uses the repository-root `flutter_rust_bridge.yaml`. If working
from `packages/flutter_servo/` (including in a standalone package checkout),
run `flutter_rust_bridge_codegen generate` there instead. The package-local
configuration targets the same bindings with paths relative to the package.
Run only one of these entry points. Then rebuild and restart the app.
See [Rust bridge troubleshooting](rust-bridge-sync.md) for stale bindings.
