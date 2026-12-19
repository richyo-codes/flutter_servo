# Known issues

These observations apply to the desktop Servo backend pinned to
[Servo 0.9 at `8640f087`](https://github.com/richyo-codes/servo/commit/8640f087431b3a8c8078f0415c3a6e070b0f0268).
They do not describe the mobile system WebView.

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
