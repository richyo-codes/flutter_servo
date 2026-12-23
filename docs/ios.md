# iOS example and native Servo plan

The example targets iOS 15+ and uses WKWebView through `webview_flutter`.
The runner still needs validation with Xcode and a physical device. This is
not a native Servo build.

## 1. Run the browser with WKWebView

On a Mac with Xcode, start an iPhone simulator. From
`packages/flutter_servo/example`, use the simulator ID from `flutter devices`:

```sh
flutter pub get
flutter devices
flutter test -d <simulator-id> integration_test/ios_webview_test.dart
flutter run -d <simulator-id>
flutter build ios --release --no-codesign
```

Verify the browser opens an HTTPS page and a bundled HTML demo. Check title
and URL updates, back/forward, reload, blocked navigation, error recovery,
keyboard and scrolling, safe areas, rotation, background/resume, and VoiceOver.
Repeat on a signed physical iPhone build before claiming device support.
For an iPhone, open `ios/Runner.xcworkspace`, choose a signing team for Runner,
and use a unique bundle identifier if needed. Run with the physical device ID.

The **iOS WebView** workflow builds the unsigned browser and checks that
WKWebView reports two successive local document titles on an iPhone simulator.
It runs on relevant pull requests or manually, without signing or distribution.

## 2. Investigate native Servo separately

Start with a feasibility branch, not a change to automatic backend selection.
Check the chosen Servo release for iOS build targets, SpiderMonkey execution
without JIT, graphics backends, required resources and licensing. Review
Apple's current engine and distribution requirements for the intended targets.
Record the first blocking dependency or a working revision and build recipe
before promising a native backend.

If feasible, link a minimal native host on a real ARM64 device. Render a
local HTML counter to a Flutter texture, verify repeated taps and resize,
and measure memory and startup against WKWebView. Test suspend/resume and
teardown before adding URL loading, navigation and text input. Only expose
an explicit Servo option once the app can reliably distinguish unsupported
builds from a working engine. Never silently replace an explicit choice.
