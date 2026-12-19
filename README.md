# Flutter Servo WebView

[![pub.dev](https://img.shields.io/pub/v/flutter_servo)](https://pub.dev/packages/flutter_servo)

Flutter Servo Embedder is a desktop-focused Flutter library for embedding web content
with Servo. It offers an alternative to platform WebViews and Chromium-based
embedding on Linux and Windows. Android and iOS use the system WebView.

Flutter Servo Embedder is an independent, third-party community project.
It is not affiliated with or endorsed by the Servo project.
See [Third-Party Notices](packages/flutter_servo/THIRD_PARTY_NOTICES.md) for
Servo's license and the source revision we embed.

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

Initialize Servo after `WidgetsFlutterBinding.ensureInitialized()`, then
mount a surface in your widget tree:

```dart
await FlutterServo.init();
```

```dart
FlutterServoSurface.url(
  content: 'https://example.com',
  fallback: const SizedBox.shrink(),
)
```

See the [embedding package guide](packages/flutter_servo/README.md) for API
usage and [native build setup](docs/native-builds.md) for build options.

## Precompiled Servo

To skip compiling Servo on Linux (x64 or ARM64) or Windows (x64), match the
native tag to your package version. For `flutter_servo` 0.3.0, add this to
your app's `pubspec.yaml` once the native release is available:

```yaml
hooks:
  user_defines:
    flutter_servo:
      prebuilt_native_tag: native-v0.3.0
```

The first build downloads Servo; later builds reuse it. Omit the setting to
build from source. See the [native build guide](docs/native-builds.md#precompiled-libraries)
for offline setup and system requirements.

## Example Browser

The [example browser](packages/flutter_servo/example) is a standalone Flutter
app with persistent desktop tabs, a bookmarks sidebar, and five embedding demos.

![The Flutter Servo example browser displaying a Space Weather bulletin with a geomagnetic activity chart, aurora illustration, and magnetometer log](docs/screenshots/rendering.png)

Download a browser bundle from **Browser CI** under **Artifacts**. Linux
offers GTK3 and GTK4 packages, and Windows offers an x64 ZIP.
See [CI builds and downloads](docs/github-actions.md).

To run the GTK3 example from source after installing the
[Linux build prerequisites](docs/linux.md):

```bash
cd packages/flutter_servo/example
flutter run -d linux
```

## Guides

For managed displays, see [Embedding in a kiosk](docs/kiosk.md) for the
desktop origin allowlist, visitor data cleanup, and their limits.

- [Linux builds and GTK4 setup](docs/linux.md)
- [Windows builds](docs/windows.md)
- [Native libraries and Rust builds](docs/native-builds.md)
- [Backend selection and mobile testing](docs/backends.md)
- [Browser demos and screen-reader testing](docs/embedding-demos.md)
