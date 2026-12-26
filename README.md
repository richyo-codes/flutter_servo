# Flutter Servo WebView

[![pub.dev](https://img.shields.io/pub/v/flutter_servo)](https://pub.dev/packages/flutter_servo)

Embed web content in Flutter with [Servo](https://servo.org/), a Rust web engine.
Flutter Servo WebView offers an alternative to platform WebViews and Chromium
on desktop. Android and iOS default to the system WebView.

![The Flutter Servo example browser displaying a Space Weather bulletin with a geomagnetic activity chart, aurora illustration, and magnetometer log](docs/screenshots/rendering.png)

## Why Servo?

[Servo](https://servo.org/about/) is a Rust web engine designed to be embedded.
Its WebView API lets Flutter host web content without shipping a standalone
browser. Rust's memory-safety guarantees in safe code help prevent classes of
memory bugs, but don't replace sandboxing or security review.

Servo can be a smaller dependency than a Chromium-based embedder. Actual
bundle size depends on the platform and build options, and Servo doesn't
offer the same web compatibility as Chromium. Test the pages your app needs.

## Embed a Page

Install [`flutter_servo` from pub.dev](https://pub.dev/packages/flutter_servo):

```bash
flutter pub add flutter_servo
```

Initialize Servo before mounting the first surface:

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

For local HTML, use `FlutterServoSurface.html` and pass the markup as
`content`. See the [package guide](packages/flutter_servo/README.md#navigation-and-input)
for navigation and input options.

Desktop builds compile Servo from source by default. To skip that step,
[use a precompiled library](docs/native-builds.md#precompiled-libraries)
that matches your package version. The Android preview bundles a prebuilt Servo AAR.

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

See [backend capabilities](docs/backends.md), [macOS setup](docs/macos.md)
and the [Android Servo preview](docs/android-servo.md).

## Example Browser

The [example browser](packages/flutter_servo/example) includes a bookmarks
sidebar and five embedding demos. On desktop, pages stay loaded as you
switch tabs.

Download a browser bundle from **Browser CI** under **Artifacts**. Linux
offers RPM and DEB packages, and Windows offers an x64 ZIP.
See [CI builds and downloads](docs/github-actions.md).

To run the Linux example from source after installing the
[Linux build prerequisites](docs/linux.md):

```bash
cd packages/flutter_servo/example
flutter run -d linux
```

## Storage and Dart callbacks

Desktop Servo uses session-only storage by default. Use `allowNavigation`
to decide which pages can open. The desktop console supports JavaScript
evaluation and logs, not a general page-to-Dart message channel.
See [storage and page communication](docs/backends.md#storage-and-page-communication).

## Guides

- **Getting started:** [Platform support](docs/backends.md) and [package changes](packages/flutter_servo/CHANGELOG.md)
- **Features:** [Tabs and shortcuts](packages/flutter_servo/example/README.md#desktop-tabs), [demos and accessibility](docs/embedding-demos.md), [kiosk controls and dialogs](docs/kiosk.md)
- **Building:** [Linux](docs/linux.md), [Linux ARM64](docs/linux-arm64.md), [Windows](docs/windows.md), [native libraries](docs/native-builds.md)
- **Development:** [Startup and scrolling benchmarks](docs/startup-benchmark.md), [CI and releases](docs/github-actions.md)
- **Troubleshooting:** [Known issues](docs/known-issues.md), [desktop bridge](docs/native-builds.md#desktop-bridge)

## License and Affiliation

Flutter Servo WebView is an independent community project. It is not
affiliated with or endorsed by the Servo project.

The Flutter plugin is licensed under the [MIT License](packages/flutter_servo/LICENSE).
See [Third-Party Notices](packages/flutter_servo/THIRD_PARTY_NOTICES.md) for Servo's license
and the source revision we embed.
