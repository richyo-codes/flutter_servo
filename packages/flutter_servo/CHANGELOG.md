## 0.4.0

* **Breaking:** Remove `FlutterServo.greet`, `FlutterServo.mvpInitialUrl` and
  `FlutterServo.mvpInitialHtml`. Pass your own URL or HTML to
  `FlutterServoSurface.url` or `FlutterServoSurface.html` instead.
* **Desktop:** Share frame validation and native API bindings across plugins.
  Drop pending control events that Servo cancels before delivery.
* **Windows:** Set `FLUTTER_SERVO_DXGI=1` to try GPU frame transfers without
  CPU readback. CPU pixel buffers remain the default.
* **Linux:** Keep frame release callbacks available during teardown and
  guard OpenGL texture deletion.
* **Android:** Add an opt-in Servo preview for ARM64 devices running Android
  10 or later. It supports URLs, local HTML, navigation, page events, touch
  and basic keyboard input. The system WebView remains the default.
* **macOS:** Add an experimental, source-only Servo plugin. Headless rendering
  has been verified, but Flutter presentation has not.
* **Example browser:** Press F12 on desktop to run JavaScript and inspect
  console output. The browser also enables JavaScript dialogs and uses Skia
  by default on Windows to reduce startup delay.

## 0.3.0

* Schedule GTK3 animations on the display frame clock by default. Set
  `FLUTTER_SERVO_FRAME_CLOCK=0` to use the fixed 16 ms timer instead.
* Upgrade the Linux and Windows renderer to Servo 0.9.0. Use
  `native-v0.3.0` for precompiled builds, or omit the tag to build from source.
* Keep multiple tabs alive on one desktop surface with
  `FlutterServoController.selectTab` and `closeBackgroundTab`.
* Add a session-wide user-agent override and improve keyboard focus, text
  composition, page context menus, and startup tracing.
* Show HTML select menus and image alt-text tooltips. Opt in to page-requested
  leave confirmation with `enableBeforeUnload`. This does not guard host loads
  or tab closure.
* Add a bookmarks sidebar, tab shortcuts, desktop file selection, and an offline
  HTML controls demo to the example browser. Prefer shared GPU frames on
  supported GTK3 Wayland systems in the example.

## 0.2.0

* Add per-view navigation, popup, permission, and website-data controls.
* Support host-handled JavaScript dialogs on desktop Servo.
* Support prebuilt Servo libraries on Linux ARM64.

## 0.1.2

* Initial release of the Servo embedding widget for Linux and Windows.
* Supports navigation, pointer and keyboard input, page zoom, and accessibility.
* Android and iOS use the platform WebView fallback.
