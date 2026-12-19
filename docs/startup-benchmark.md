# Browser startup benchmark

Build the Linux release example with the instrumented plugin, then run from
the repository root:

```sh
python3 tools/benchmark_browser_startup.py \
  packages/flutter_servo/example/build/linux/x64/release/bundle/flutter_servo_example \
  --runs 15 --trace /tmp/servo-startup.json
```

Open the JSON in Perfetto's trace viewer. Each run has its own track. Use the
same app build and display backend for comparisons. To run without a desktop
session, prefix the command with `xvfb-run -a env GDK_BACKEND=x11`. A virtual
display does not represent Wayland, Windows, or RDP performance.

On GTK3 Wayland compare the default run with the same command prefixed by
`FLUTTER_SERVO_GPU_TEXTURES=0`. Check the first-texture counts for `shared`
versus `upload`; a GPU renderer can still use CPU transfer. Older plugins
that omit the transfer mode report `unknown`. This measures startup, not
steady-state scroll performance.

The default loopback page removes internet variability. Pass `--url` to
measure a representative site separately. Each run starts a new process with
temporary Servo storage; OS caches are not flushed.

Times are measured when the harness receives log lines. Texture acquisition
means Flutter's raster thread obtained a Servo texture, not that the desktop
compositor presented it or that all page resources finished loading. Frame
markers are opt-in through `FLUTTER_SERVO_TRACE_STARTUP=1`.

Native bridge loading includes resolving the Rust library. First Servo paint
measures the WebView paint and context preparation calls. Paint to texture
publication includes framebuffer readback on the CPU transfer path. These are
host timings, not GPU fence timings. Head parsing and texture publication are
measured from navigation separately because their notifications can race.

On Windows, build the release example and run this from the repository root:

```powershell
python tools/benchmark_browser_startup.py packages/flutter_servo/example/build/windows/x64/runner/Release/flutter_servo_example.exe --runs 10 --trace servo-startup-windows.json
```

Run once on the local desktop and once over RDP if possible. The Servo
graphics log identifies the renderer; compare initialization and texture
acquisition times separately. Rerun with `--url` for the site that felt slow.
The optional main-document request marker records Servo's resource callback,
not socket or DNS timing. Load completion is reported when observed within
`--load-wait` seconds of the first texture.
