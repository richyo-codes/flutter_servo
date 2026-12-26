# Browser backends

The package and example require Flutter 3.47 or newer and Dart 3.13 or newer
(below Dart 4). These declarations match the current resolved WebView platform
implementations. The default Android example requires API 24. The iOS runner
targets iOS 15+ and awaits validation on macOS.

The default `auto` policy uses Servo on Linux, Windows and
[experimental macOS](macos.md), and `webview_flutter` on Android/iOS.
Flutter web reports `unsupported-backend`. macOS requires a source build;
the desktop table below describes the validated Linux and Windows paths.

| Capability | Linux and Windows | Android and iOS |
| --- | --- | --- |
| Default engine | Servo | Android WebView or WKWebView |
| Native build | Rust source or matching precompiled library | No Rust build |
| Mounted surfaces | One per Flutter engine | Multiple with separate controllers |
| Live tabs on one surface | `selectTab` | Use separate WebViews |
| Page zoom and proxy overrides | Supported | Not exposed by this package |
| Page menus | Opt in with `enableContextMenu` | System menus |

The table describes the default backends. On ARM64 Android 10+, the opt-in
[Servo preview](android-servo.md) uses `FlutterServoBackend.androidServo`
for URLs and HTML with a separate AAR. It supports one surface, navigation,
title and load events, touch and basic text input. It does not support the
desktop controls or host navigation policies. See the [iOS plan](ios.md)
for the separate WKWebView and native Servo milestones.

## Choose a backend

```dart
await FlutterServo.init(); // Choose the platform default.
```

To require Servo on Linux or Windows, choose it as the app default:

```dart
await FlutterServo.init(backend: FlutterServoBackend.servo);
```

Or require it for just one surface:

```dart
FlutterServoSurface.url(
  content: 'https://example.com',
  fallback: const SizedBox.shrink(),
  backend: FlutterServoBackend.servo,
  onError: (error) => debugPrint(error.message),
);
```

Use `FlutterServoBackend.webview` to require the system WebView on Android
or iOS. An explicit unsupported choice reports an error and displays the
fallback rather than selecting another engine.
Select your backend before mounting a surface. Use
`resolveFlutterServoBackend(...)` and its capability getters to decide which
settings to display.

The static navigation API controls one active surface. To mount multiple
mobile WebViews, give each its own `FlutterServoController` and navigate
through those controllers. On desktop, switching tabs keeps pages alive
but displays only one at a time. Use a matching native library for
[desktop tabs](../packages/flutter_servo/example/README.md#desktop-tabs).

## Common behavior

Both adapters accept HTML and URLs, emit load/navigation/error callbacks, and
support `FlutterServo.goBack()`, `goForward()`, and `reload()`. Changes to
`reloadRevision` reload the supplied content. WebView reports started/complete/
failed; it does not claim a first texture frame from a percentage progress event.
Main-frame resource failures fail the load; subresource failures do not.

## Storage and page communication

**Do logins survive a restart?** Desktop Servo starts without a persistent
profile directory. Cookies and `localStorage` can survive reloads in the same
engine but are not restored after an app restart. There is no Dart API to
choose a persistent profile. Android WebView and WKWebView use their own
platform stores.

Use `controller.clearCookies()` to clear the backend's cookie store, not just
one tab. Desktop also supports `controller.clearSiteData(site)` for cookies
and web storage. See [scope and limitations](kiosk.md#end-a-visitor-session).

**Can Dart intercept navigation?** Pass `allowNavigation` to allow or block
a navigation. Use `FlutterServoNavigationPolicy` for handoff to the host.
This is not a network request filter. `onNavigationStateChanged` reports
changes but cannot veto them. The Android Servo preview does not support
host navigation policies. See [navigation examples](kiosk.md).

**Can a page send messages to Dart?** The package does not expose a general
JavaScript message channel or bind Dart functions to page globals. On desktop,
`controller.evaluateInConsole()` runs JavaScript in the active tab with
`onConsoleMessage` enabled. That callback receives results, exceptions and
console output. Treat page output as untrusted, not as authorization to
perform native actions.

## Differences

- By default Android uses its system WebView and iOS uses WKWebView.
- Native WebViews own rendering, touch, keyboard, selection, and native menus.
  `enableContextMenu` controls only Servo's custom menu, not OS WebView menus.
- `enableInputPlumbing: false` blocks Flutter pointer delivery on mobile; it is
  not a security boundary and does not disable scripts or previously focused IME.
- JavaScript is enabled on the mobile adapter, matching the default Servo setup.
- Explicit proxy overrides are Servo-only and throw `UnsupportedError` on mobile.
  Cookie stores, codecs, TLS policies, and network behavior are backend-specific.
- Mobile Native Assets builds skip Rust. No Android NDK Servo build is required.
- Real OAuth should still use the system browser, not either embedded backend.

Desktop Servo provides page context menus, modifier-aware keyboard selection, repeat
events, and system clipboard support. Flutter forwards IME preedit and Unicode
commits. Surrounding-text editing, reconversion, and autofill are unimplemented,
and native candidate-window behavior still needs interactive validation.

On desktop, use `FlutterServoController.requestFocus()` to return keyboard
focus to the page after handling a browser command. The surface reports
`onFaviconChanged` (PNG bytes) and `onStatusTextChanged` (for example, a hovered
link). Clear the corresponding UI when the callback receives null. Treat
status text as page information, not as a verified origin or navigation event.
These callbacks require a native library built with the metadata support.

## Isolation

Desktop Servo runs inside the host process. The Linux Flatpak confines the
whole application, with network, display, and GPU access. Per-page isolation
would require a separate Servo worker and an IPC boundary.

See [Embedding in a kiosk](kiosk.md) for the desktop navigation allowlist,
cookie and site-data scope, and deployment checks.

Run a bundled demo without networking using the installed Flatpak:

```bash
flatpak run --unshare=network ca.richyoung.flutter_servo_browser
```

## Testing

`flutter test` in the package covers platform routing and the mobile adapter with
a fake WebView platform, including navigation, failure, and disposal. Desktop
tests explicitly target Linux. These tests do not validate OS rendering or IME.

### Android example

See the [example Android project](../packages/flutter_servo/example/android/)
for Gradle, Android Gradle Plugin and Kotlin versions. The app targets Java 17 bytecode. Use `flutter doctor -v` to check which JDK
and Android SDK Flutter is using.

Run `./tools/test_android.sh` from the repository root to validate the responsive
browser UI and build an Android debug APK. The output is
`packages/flutter_servo/example/build/app/outputs/flutter-apk/app-debug.apk`.

Run `flutter run -d <android-device>` from `packages/flutter_servo/example` to
test the mobile browser. Test HTTPS, bundled demos, keyboard input, back/forward,
reload, video, background/resume, and closing during navigation. Android requires
Internet permission (already present in the example). HTTPS is the default;
cleartext and TLS policies are not relaxed by this package. An iOS host app must
provide its own runner and meet the deployment requirements of webview_flutter.

### Android rendering diagnostics

If the WebView goes blank or flickers and the log says `Using HCPP platform
view rendering strategy`, compare Flutter's Hybrid Composition++ (HCPP) path
with the alternative composition path. Both use the Android system WebView,
not Servo. A successful APK build does not test on-device composition.

From `packages/flutter_servo/example`, use the same phone and bundled demo
for both runs. Stop each run with `q` before starting the next. On Flutter
SDKs that expose the HCPP flag, run:

```bash
flutter devices
flutter run -d DEVICE_ID --enable-impeller --enable-hcpp
flutter run -d DEVICE_ID --enable-impeller --no-enable-hcpp
```

Replace `DEVICE_ID` with the ID from `flutter devices`. Check the logs for the
actual rendering strategy. Repeat the same scroll, keyboard, rotation, and
background/resume sequence. If only the first run fails, HCPP is a suspect.
If both fail, try `flutter run -d DEVICE_ID --no-enable-impeller --no-enable-hcpp`
to isolate the renderer.

Record the device model, Android and Flutter versions, and the action that
triggered the visible failure. Include nearby `SurfaceComposerClient` buffer
errors or Impeller `No surface available` messages. These logs alone do not
establish a rendering bug.
