# Known issues

These observations apply to the desktop Servo backend pinned in
[Cargo.toml](../packages/flutter_servo/rust/Cargo.toml).
They do not describe the mobile system WebView.

## Experimental Windows texture sharing

The Windows plugin uses CPU pixel buffers by default. To test DXGI sharing,
set `$env:FLUTTER_SERVO_DXGI = '1'` in PowerShell before launching the app.
This changes how Flutter receives Servo frames, not whether Servo uses a GPU.
Set `$env:FLUTTER_SERVO_TRACE_STARTUP = '1'` to distinguish
`texture_acquired shared` from `texture_acquired upload`.

If the page is black, restart with `$env:FLUTTER_SERVO_DXGI = '0'` to keep
hardware rendering but transfer pixels through the CPU. A trace showing
`texture_acquired shared` confirms descriptor delivery, not visible pixels.

The experimental path unbinds Servo's surface, copies it on the GPU into a
separate texture, then rebinds the original before publishing the copy.
`texture_published shared gpu-copy` identifies this path. It avoids CPU
readback but waits for GPU completion and is not zero-copy. Use a matching
Rust source build: older DLLs without the copy callback use CPU upload.
Copy failures also use CPU upload, but Flutter-side import failures cannot
be detected by this fallback. Verify visible pixels, resize and shutdown on
Windows hardware before relying on it.

## Slow first window on Windows with Impeller

Servo can finish loading before Flutter displays the window. If the startup
trace shows a long gap between `texture_published` and `texture_acquired`,
[compare Flutter renderers](windows.md#example-startup) before changing
Servo's rendering settings. See [Flutter #191860](https://github.com/flutter/flutter/issues/191860).

The example uses Skia by default. Set `FLUTTER_SERVO_IMPELLER=1` to retest
Impeller. This switch belongs to the example runner, not the plugin.
Other Windows apps can test Skia by adding this line after constructing
`flutter::DartProject project` in `windows/runner/main.cpp`, before creating
the Flutter view:

```cpp
project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
```

Rebuild the app and compare on the same machine. This changes Flutter's UI
renderer, not Servo's GPU selection.

## Dropdowns can take two clicks

Click an unfocused HTML `<select>` on a freshly loaded page. The first click
can focus the control but immediately dismiss its picker. **Click the same
control again** to open it.

The Linux native probe reproduced the dismissal without Flutter. If Servo
closes the picker before the host receives it, the bridge drops both the
open and close events. See [Servo issue #50239](https://github.com/servo/servo/issues/50239)
and [proposed fix #50649](https://github.com/servo/servo/pull/50649).

To check a rebuilt Linux debug library from the repository root:

```sh
xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1 python3 tools/test_servo_accessibility.py \
  packages/flutter_servo/rust/target/debug/librust_lib_flutter_servo.so \
  --single-click-select
```

The strict check clicks an unfocused picker once. The regular
`--form-controls` check focuses the picker before clicking to test grouped
options, disabled items and selection changes independently of this issue.

## Some HTML tooltips do not appear

Hover over `<div title="Help">Hover here</div>`. The bridge receives no
tooltip event for this element, although it does receive one for an image
with `alt="Help"`. Flutter can only display tooltips that Servo reports.

If you control the page, put essential instructions in visible text next
to the control rather than relying on hover.
