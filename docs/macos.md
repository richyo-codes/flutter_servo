# macOS Servo backend (experimental)

The Rust engine rendered and exported pixels on a Mac using software OpenGL.
On-screen presentation in Flutter remains unverified. The plugin builds
Servo from source; there is no precompiled macOS archive.

## What the tests cover

- The [native probes](../tools/macos/README.md) check the Rust library and
  rendered pixels without Flutter.
- The **macOS Servo** workflow compiles the adapter and tests Core Video
  pixel conversion and buffer ownership. A `v*` tag push or a manual run with
  `build_servo` enabled also builds a disposable Flutter app and probes its packaged Rust
  framework. It does not launch the app.
- The manual check below exercises the Flutter texture, input and window
  lifecycle on a Mac.

## Build and verify

Use a Metal-capable Mac with Flutter, Xcode, CocoaPods, and the Rust toolchain
pinned by the package.

Test the plugin from a disposable macOS app, starting at the repository root:

```sh
package="$PWD/packages/flutter_servo"
demo="$(mktemp -d)/servo_smoke"
flutter create --platforms=macos "$demo"
cd "$demo"
flutter pub add "flutter_servo:{path: $package}"
```

Replace the test app's `lib/main.dart` with:

```dart
import 'package:flutter/widgets.dart';
import 'package:flutter_servo/flutter_servo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterServo.init();
  runApp(const Directionality(
    textDirection: TextDirection.ltr,
    child: FlutterServoSurface.html(
      content: '<body style="background:red"><button '
          'onclick="document.body.style.background=\'blue\'">Change color</button>',
      fallback: Text('Opening Servo'),
    ),
  ));
}
```

Run `flutter run -d macos`. Check the first red frame without pointer input,
click the button for blue, resize the window, then close it. This tests channel
registration, channel order in pixel conversion, input and lifecycle. Use a
Metal-capable Mac for presentation. For network pages, the sandboxed host app
also needs the outgoing network client entitlement.

## Implementation

The CocoaPods plugin opens the bundled native asset, registers a Flutter
texture and pumps Servo on the main queue using coalesced wake notifications.
It copies owned RGBA frames to Metal-compatible BGRA pixel buffers, respecting
row stride. Flutter retains its own reference when acquiring a frame. This
is not zero-copy rendering. The plugin does not share GPU textures directly.

The [shared desktop contract](desktop-backends.md) describes how this relates
to the other desktop plugins.
