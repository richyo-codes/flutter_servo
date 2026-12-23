# iOS implementation plan

The package routes iOS to WKWebView through `webview_flutter`. The example
does not yet have an iOS runner. Neither the example nor native Servo has been
validated on iOS. Keep these as separate milestones.

## 1. Run the browser with WKWebView

On a Mac with Xcode, generate an iOS runner in a temporary Flutter project
using the same Flutter version and example name. Bring only the runner into
`packages/flutter_servo/example/ios`. Review its bundle ID, deployment target,
plugin registration, signing and network settings before committing.
Keep the app on `FlutterServoBackend.auto`. Do not add the Android AAR,
desktop Rust library, or broad network exceptions.

From the example directory:

```sh
flutter pub get
flutter build ios --simulator --debug
flutter run -d <simulator-id>
flutter build ios --release --no-codesign
```

Verify the browser opens an HTTPS page and a bundled HTML demo. Check title
and URL updates, back/forward, reload, blocked navigation, error recovery,
keyboard and scrolling, safe areas, rotation, background/resume, and VoiceOver.
Repeat on a signed physical iPhone build before claiming device support.
Add a path-filtered macOS CI job for the unsigned build and simulator smoke
test once the runner works. Keep signing and distribution out of that job.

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
