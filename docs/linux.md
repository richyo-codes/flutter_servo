# Linux Builds

The default Linux build uses GTK3 with standard Flutter. The GTK4 build
requires the [Flutter GTK4 fork](https://github.com/richyo-codes/flutter) and
uses a separate `build/linux-gtk4` output directory.

## GTK3

Install Flutter's [Linux desktop prerequisites](https://docs.flutter.dev/platform-integration/linux/setup).
The plugin requires the GBM and libepoxy development packages. To compile
Servo from source, see the native dependency install step in
[Build Servo Native Assets](../.github/workflows/build-native-assets.yml).
You can also use a [precompiled Servo library](native-builds.md).

From the repository root:

```bash
cd packages/flutter_servo/example
flutter run -d linux
flutter build linux --release
```

The release bundle is in `build/linux/x64/release/bundle` under the example.

The GTK3 plugin uses the Flutter view's frame clock for Servo animations in
all host apps, not just the example. Launch the app with
`FLUTTER_SERVO_FRAME_CLOCK=0` to use the fixed 16 ms timer for the entire
process. See [GTK3 scrolling](startup-benchmark.md#gtk3-scrolling) to compare modes.

## GTK4

For a local debug engine build, run from the repository root:

```bash
export FLUTTER_BIN=/path/to/flutter-gtk4/bin/flutter
export LOCAL_ENGINE_SRC=/path/to/flutter-gtk4/engine/src
bash tools/gtk4_build.sh
```

The wrapper uses the fork's `host_debug_unopt` engine. It can find Flutter on
`PATH` and defaults `LOCAL_ENGINE_SRC` to the SDK's `engine/src` directory.
The GTK3 wrappers `tools/gtk3_build.sh` and `tools/gtk3_build_release.sh` are
available for testing a local fork engine.

If the fork is configured with a prebuilt engine, build from the example:

```bash
FLUTTER_LINUX_GTK=gtk4 /path/to/flutter-gtk4/bin/flutter build linux --release --linux-gtk=gtk4
```

See [GitHub Browser Builds](github-actions.md) for the pinned fork and engine,
the installer used by CI, and RPM and DEB packages for both GTK variants.

## GPU Transfer

The GTK3 example tries GPU sharing automatically when `WAYLAND_DISPLAY` is
set, `GDK_BACKEND` is unset or `wayland`, and `LIBGL_ALWAYS_SOFTWARE` is unset.
Set `FLUTTER_SERVO_GPU_TEXTURES=0` before launch to disable sharing. The
runner preserves your `DRI_PRIME` and `LIBGL_ALWAYS_SOFTWARE` settings.
Other host apps must opt in with `FLUTTER_SERVO_GPU_TEXTURES=1` before launch.

The plugin copies the Servo framebuffer into reusable EGL image storage and
blits it into Flutter's texture, flipping it vertically. Across EGL displays
it uses a linear GBM DMA-BUF. This avoids CPU pixel readback, not all GPU
copies. Drivers without native fence FD support use blocking synchronization.
If Flutter uses GLX rather than EGL, or sharing fails, frames use CPU upload.

To check the actual transfer path from the repository root:

```sh
app=packages/flutter_servo/example/build/linux/x64/release/bundle/flutter_servo_example
FLUTTER_SERVO_TRACE_STARTUP=1 "$app"
```

Look for `servo-startup texture_acquired shared` or `texture_acquired upload`.
This reports the first page frame; the renderer name alone does not prove
sharing. See the [startup benchmark](startup-benchmark.md) for repeated runs.

Run `bash tools/run_shared_frame_probe.sh` from the repository root to check
same-display and cross-display transfers on your driver.
