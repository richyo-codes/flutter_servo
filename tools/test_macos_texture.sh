#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
package="$root/packages/flutter_servo"
engine="${FLUTTER_ROOT:?Set FLUTTER_ROOT to the Flutter SDK}/bin/cache/artifacts/engine/darwin-x64"
frameworks=("$engine"/FlutterMacOS.xcframework/macos-*/FlutterMacOS.framework)
if [[ ${#frameworks[@]} -ne 1 || ! -d "${frameworks[0]}" ]]; then
  echo "Expected a FlutterMacOS framework. Run flutter precache --macos." >&2
  exit 1
fi
framework_dir="$(dirname "${frameworks[0]}")"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT

xcrun clang++ -std=c++17 -Wall -Werror -pthread \
  "$package/native/test/desktop_frame_test.cpp" -o "$out/desktop_frame_test"
"$out/desktop_frame_test"
xcrun clang++ -std=c++17 -fobjc-arc -Wall -Werror -UNDEBUG \
  -I"$package/native" -I"$package/macos/Classes" \
  -F"$framework_dir" -Wl,-rpath,"$framework_dir" \
  -framework FlutterMacOS -framework Cocoa -framework CoreVideo -framework Accelerate \
  "$package/macos/Classes/FlutterServoPlugin.mm" \
  "$package/macos/Classes/ServoTexture.mm" \
  "$package/macos/test/servo_texture_test.mm" -o "$out/servo_texture_test"
"$out/servo_texture_test"
