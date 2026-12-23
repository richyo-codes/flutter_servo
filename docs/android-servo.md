# Servo on Android

The example browser has two Android builds. **WebView** is the default (API 24+).
**Servo** is an opt-in ARM64 preview (Android 10/API 29+). The Servo browser
rendered example.com and loaded a second address on a Pixel 9 Pro. The renderer
reported Mali-G715 and OpenGL ES 3.2. This is not a claim of desktop parity.

## Try the browser

Download and extract an artifact from [Android Debug APKs](https://github.com/richyo-codes/flutter_servo/actions/workflows/android.yml)
or build on Linux from the repository root:

| Build command | APK in `packages/flutter_servo/example/build/app/outputs/flutter-apk/` |
| --- | --- |
| `bash tools/build_android_debug.sh webview` | `browser-webview-debug.apk` |
| `bash tools/build_android_debug.sh servo` | `servo-preview-arm64-debug.apk` |

The Servo APK uses the same browser UI with a separate app ID ending in
`.servopreview`. It starts at https://example.com. Older preview artifacts
ran only the local counter. CI builds and inspects both APKs; it does not
test on a device.

## Run from source

Install Android compile SDK 37.2. The preview uses [upstream Servo 0.9.0](https://github.com/servo/servo/releases/tag/v0.9.0),
not the patched desktop library. To launch on a connected ARM64 device:

```sh
aar="$(mktemp -d)/servo-aarch64-android.aar"
curl -fLsS https://github.com/servo/servo/releases/download/v0.9.0/servo-aarch64-android.aar -o "$aar"
echo "a0d405b1a1eb008ce06b00d16ef9d1b459ab621bf0d5b564c9e079243b5736da  $aar" | sha256sum -c - || exit 1
cd packages/flutter_servo/example
FLUTTER_SERVO_ANDROID_AAR="$aar" flutter run --dart-define=FLUTTER_SERVO_ANDROID=true
```

For the isolated touch and resize demo use
`FLUTTER_SERVO_ANDROID_AAR="$aar" flutter run -t lib/android_servo.dart`.
Fully stop the app between runs. The JNI engine initializes once per process.

## Embed in a host

Use the current source checkout. Mirror the [example Gradle configuration](../packages/flutter_servo/example/android/app/build.gradle.kts)
in the host app: include the verified AAR as an implementation dependency,
set the compile SDK to 37.2, require API 29+, and package ARM64 only. Pass
`FLUTTER_SERVO_ANDROID_AAR` as an absolute path during the build. The plugin
uses it for compilation; the app bundles the library. The Dart define above
only selects the engine in the example.

```dart
FlutterServoSurface.url(
  backend: FlutterServoBackend.androidServo,
  content: 'https://example.com',
  fallback: const Text('Servo unavailable'),
  onError: (error) => debugPrint(error.code),
)
```

Alternatively set `FlutterServo.init(backend: FlutterServoBackend.androidServo)`
for the app. Missing JNI support reports an error rather than switching engines.
Omit the AAR and use `auto` for a normal WebView build.

## Scope and device checks

- One Servo surface per process. Test HTTP(S) navigation, local HTML, Back,
  Forward, reload, title and address changes. A page-initiated navigation can
  take time to signal start. A stopped load also triggers the JNI end callback.
- Test tapping a text field, typing, deleting, and submitting. The keyboard
  bridge sends committed characters, Backspace and Enter. It does not mirror
  selection, full IME composition, or autofill. Alerts are notifications;
  confirm and prompt replies are not supported.
- Follow a link, edit a form, then rotate and background the app. On resume
  check that the same page, history and edits remain. The mounted surface
  pauses painting rather than reloading. Android process death is not covered.
- This is a debug preview using an internal JNI API. Use trusted content only.
  The host accepts HTTP(S) URLs without credentials and raw HTML. This is not a
  navigation sandbox. A supplied navigation policy is rejected because JNI
  cannot enforce it. No desktop tabs, cookie management, permission prompts,
  upload picker, download handling, or developer console on this backend yet.
