# flutter_servo

Flutter Servo WebView embeds web content using Servo as an alternative to
platform WebViews and Chromium on desktop. Android and iOS default to the
system WebView.

## Embed a Page

Run `flutter pub add flutter_servo`, then initialize the package before
mounting your first surface:

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_servo/flutter_servo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterServo.init();
  runApp(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      builder: (_, _) => FlutterServoSurface.url(
        content: 'https://example.com',
        fallback: const Center(child: Text('Web content unavailable')),
      ),
    ),
  );
}
```

For local content, replace `FlutterServoSurface.url` with
`FlutterServoSurface.html` and pass HTML as `content`.

Desktop builds compile Servo from source by default. On Linux and Windows,
you can [use a precompiled library](#precompiled-servo) to skip that step.

## Platform Compatibility

| Platform | Engine | Status | Build notes |
| --- | --- | --- | --- |
| Linux | Servo | Supported | x64 and ARM64, standard Flutter |
| Windows | Servo | Supported | x64 |
| macOS | Servo | **Experimental** | Source build only. Headless rendering verified; Flutter presentation unverified. |
| Android | System WebView | Default | No Servo build required |
| Android 10+ (ARM64) | Servo | Preview | Opt in with the Servo AAR |
| iOS | WKWebView | Default | No Servo build required |
| Web | None | Unsupported | No browser backend |

See [backend capabilities](https://github.com/richyo-codes/flutter_servo/blob/main/docs/backends.md), [macOS setup](https://github.com/richyo-codes/flutter_servo/blob/main/docs/macos.md)
and the [Android Servo preview](https://github.com/richyo-codes/flutter_servo/blob/main/docs/android-servo.md).

## Why Servo?

[Servo](https://servo.org/about/) is a Rust web engine built for embedding.
It offers a potentially smaller alternative to bundling Chromium, and safe
Rust helps prevent classes of memory bugs. Bundle sizes vary by build, and
Servo isn't a drop-in replacement for Chromium's web compatibility.

## Android Servo Preview

The source checkout supports `FlutterServoBackend.androidServo` for URLs and
local HTML on ARM64 Android 10+. It requires the Servo AAR and Android
compile SDK 37.2.
See [Android setup and limitations](https://github.com/richyo-codes/flutter_servo/blob/main/docs/android-servo.md)
before enabling it. Use trusted content only; the preview cannot enforce
host navigation policies.

## Navigation and Input

Desktop surfaces support navigation, page zoom, monitor DPI, keyboard and
pointer input, and Servo context menus. Pass `enableContextMenu: true` from a
Material host to show page menus. Set `pageZoom` from 0.5 to 3.0 for page
scaling without reloading. See [backend capabilities](https://github.com/richyo-codes/flutter_servo/blob/main/docs/backends.md)
for platform differences.

Pass a `FlutterServoController` to a surface to load URLs or HTML, navigate
back and forward, reload, or set desktop zoom. Use one controller per
surface. Mobile WebViews can run independently with separate controllers.

On desktop, mount one surface per engine.
`controller.selectTab(id)` switches between live tabs on that surface.
For HTML dropdowns and image tooltips, see
[known issues](https://github.com/richyo-codes/flutter_servo/blob/main/docs/known-issues.md)
for first-click and hover limitations.

Set `onPickUploadFiles` to handle file inputs and `enableBeforeUnload: true`
to confirm page-initiated navigation when Servo requests it. This does not
protect host loads, closing tabs, or quitting the app.

Desktop cookies and `localStorage` do not persist across app restarts by
default. Use `allowNavigation` to intercept navigation. The desktop developer
console is not a general JavaScript-to-Dart message channel.
See [storage and page communication](https://github.com/richyo-codes/flutter_servo/blob/main/docs/backends.md#storage-and-page-communication).

Building a kiosk? See [navigation restrictions and visitor data](https://github.com/richyo-codes/flutter_servo/blob/main/docs/kiosk.md)
before enabling remote content. These controls require a matching native build
and are not a substitute for OS isolation or outbound network policy.

## Precompiled Servo

To skip compiling Servo on Linux (x64 or ARM64) or Windows (x64), add this
to your app's `pubspec.yaml`. Use the [native release](https://github.com/richyo-codes/flutter_servo/releases)
matching your installed package. Replace `X.Y.Z` with the resolved
package version from `pubspec.lock` after checking that the release exists:

```yaml
hooks:
  user_defines:
    flutter_servo:
      prebuilt_native_tag: native-vX.Y.Z
```

The first build downloads Servo; later builds reuse it. Omit the setting to
build from source. See the
[native build guide](https://github.com/richyo-codes/flutter_servo/blob/main/docs/native-builds.md#precompiled-libraries)
for offline setup and system requirements.

## Build and Test

- [Known issues and workarounds](https://github.com/richyo-codes/flutter_servo/blob/main/docs/known-issues.md)
- [Linux builds](https://github.com/richyo-codes/flutter_servo/blob/main/docs/linux.md)
- [Windows setup](https://github.com/richyo-codes/flutter_servo/blob/main/docs/windows.md)
- [Precompiled libraries, profiling, and desktop bridge](https://github.com/richyo-codes/flutter_servo/blob/main/docs/native-builds.md)
- [Example browser and screen-reader tests](https://github.com/richyo-codes/flutter_servo/blob/main/docs/embedding-demos.md)
- [CI artifacts and Linux packages](https://github.com/richyo-codes/flutter_servo/blob/main/docs/github-actions.md)

## License and Affiliation

Flutter Servo WebView is an independent community project. It is not
affiliated with or endorsed by the Servo project.

The Flutter plugin is licensed under the [MIT License](LICENSE).
See [Third-Party Notices](THIRD_PARTY_NOTICES.md) for Servo's license
and the source revision we embed.
