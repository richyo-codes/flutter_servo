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

If Servo paints but cannot export a usable handle, the plugin switches to a CPU
texture. This includes keyed-mutex surfaces that Servo still owns while
rendering. Waiting for a page to paint does not trigger a switch. An import
failure inside Flutter is not detected by this fallback. Published descriptors
retain an imported D3D resource across resize and shutdown, independently of
Servo's surface ownership. The ownership policy has native regression tests;
actual D3D import, cross-context synchronization and resize/shutdown behaviour
still need Windows hardware testing.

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

The Linux native probe received `hideSelect` on the first click without
Flutter involved. See [Servo issue #50239](https://github.com/servo/servo/issues/50239)
and [proposed fix #50649](https://github.com/servo/servo/pull/50649).

To check a rebuilt Linux debug library from the repository root:

```sh
xvfb-run -a env LIBGL_ALWAYS_SOFTWARE=1 python3 tools/test_servo_accessibility.py \
  packages/flutter_servo/rust/target/debug/librust_lib_flutter_servo.so \
  --single-click-select
```

The strict check expects the picker to open on the first click. The regular
`--form-controls` check allows one retry, so a passing result there does not
confirm a fix.

## Some HTML tooltips do not appear

Hover over `<div title="Help">Hover here</div>`. The bridge receives no
tooltip event for this element, although it does receive one for an image
with `alt="Help"`. Flutter can only display tooltips that Servo reports.

If you control the page, put essential instructions in visible text next
to the control rather than relying on hover.
