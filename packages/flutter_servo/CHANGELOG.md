## Unreleased

* **Breaking:** Remove the template helpers `FlutterServo.greet`,
  `mvpInitialUrl` and `mvpInitialHtml`. Supply your own URL or HTML instead.

* Add an opt-in Android ARM64 Servo backend and example browser build
  with HTTP(S), HTML, navigation, page events, touch and basic keyboard input.
  Android WebView remains the default.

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
