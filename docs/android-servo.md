# Android Servo preview

This experiment displays trusted local HTML on a Flutter texture. It uses
the ARM64 AAR from [upstream Servo 0.9.0](https://github.com/servo/servo/releases/tag/v0.9.0),
not the patched desktop engine. It requires Android 10 (API 29) or newer
on the device and Android compile SDK 37.2 on the build host.

## Run the demo

From the repository root, with GitHub CLI and Flutter installed:

```sh
mkdir -p /tmp/flutter-servo-android-090
gh release download v0.9.0 -R servo/servo -p servo-aarch64-android.aar -D /tmp/flutter-servo-android-090
aar=/tmp/flutter-servo-android-090/servo-aarch64-android.aar
echo "a0d405b1a1eb008ce06b00d16ef9d1b459ab621bf0d5b564c9e079243b5736da  $aar" | sha256sum -c -
```

Only continue if the checksum matches. Connect an ARM64 Android device:

```sh
cd packages/flutter_servo/example
FLUTTER_SERVO_ANDROID_AAR="$aar" flutter run -t lib/android_servo.dart
```

To build without a device, use this command from the same directory:

```sh
FLUTTER_SERVO_ANDROID_AAR="$aar" flutter build apk --debug --target-platform android-arm64 -t lib/android_servo.dart
```

The preview installs with the suffix `.servopreview`. Check that the page
appears without interaction, each tap increments the counter once, and
rotation updates the dimensions without stretching the page. Background and
resume the app: the page should reload and respond to taps again.

## Scope

- `AndroidServoPreview(html: ...)` is a separate experimental widget. The
  regular Android backend remains the system WebView. Omit the environment
  variable for a normal build without the AAR.
- The example app bundles the AAR. The plugin compiles against its internal
  `JNIServo` API, which may change across releases. This is a debug experiment,
  not a supported release or minified build.
- One preview per process. Servo initializes once on a dedicated thread.
  Closing the widget releases the surface but does not terminate the engine.
  Fully stop the app between runs rather than hot restarting it.
- Only use HTML you trust. This is not an offline sandbox. Scripts, links and
  subresources can initiate network requests. No host navigation restrictions,
  permission UI, IME, dialogs, or desktop controller integration are provided.
