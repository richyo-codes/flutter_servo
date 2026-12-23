#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../packages/flutter_servo/example"
variant=${1:-}
out=build/app/outputs/flutter-apk
case "$variant" in
  webview)
    unset FLUTTER_SERVO_ANDROID_AAR
    args=(-t lib/main.dart)
    name=browser-webview
    ;;
  servo)
    aar=${FLUTTER_SERVO_ANDROID_AAR:-}
    if [[ -z "$aar" ]]; then
      tmp=$(mktemp -d)
      trap 'rm -f "$tmp/servo.aar"; rmdir "$tmp"' EXIT
      aar=$tmp/servo.aar
      curl -fLsS --retry 3 -o "$aar" \
        https://github.com/servo/servo/releases/download/v0.9.0/servo-aarch64-android.aar
    fi
    printf '%s  %s\n' a0d405b1a1eb008ce06b00d16ef9d1b459ab621bf0d5b564c9e079243b5736da "$aar" | sha256sum -c -
    export FLUTTER_SERVO_ANDROID_AAR="$aar"
    args=(--target-platform android-arm64 --dart-define=FLUTTER_SERVO_ANDROID=true -t lib/main.dart)
    name=servo-preview-arm64
    ;;
  *) echo "Usage: $0 webview|servo" >&2; exit 2 ;;
esac

flutter build apk --debug "${args[@]}"
apk=$out/app-debug.apk
files=$(unzip -Z1 "$apk")
if [[ "$variant" == servo ]]; then
  grep -Fxq 'lib/arm64-v8a/libservoshell.so' <<< "$files" || {
    echo 'ARM64 Servo library missing from preview APK' >&2
    exit 1
  }
elif grep -Eq '/libservoshell\.so$' <<< "$files"; then
  echo 'Unexpected Servo library in WebView browser APK' >&2
  exit 1
fi
cp "$apk" "$out/$name-debug.apk"
echo "Verified $PWD/$out/$name-debug.apk"
