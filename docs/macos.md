# macOS Servo backend (experimental)

The Rust engine rendered and exported pixels on a Mac using software OpenGL.
The new Flutter adapter has not yet been built or exercised on macOS. Do not
treat a passing engine probe as proof that Flutter can present the texture.

## Build and verify

Use a Mac with Flutter, Xcode, CocoaPods, and the Rust toolchain pinned by
the package. This is a source build; the published Linux and Windows native
archives do not contain macOS libraries. See [native probes](../tools/macos/README.md)
for the headless checks.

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
is not zero-copy rendering. IOSurface-backed GPU sharing is future work.

The [shared desktop contract](desktop-backends.md) describes how this relates
to the other desktop plugins.
