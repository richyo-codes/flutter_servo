#!/usr/bin/env bash
# Run from the repository root on Linux. No Servo build or network required.
set -euo pipefail
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/tools" "$root/packages/flutter_servo/rust/src"
cp tools/{native_cache_key,package_native_assets}.sh "$root/tools/"
cd "$root"
git init -q
commit() {
  git add -- "$@"
  git -c user.name=test -c user.email=test@example.invalid commit -qm fixture
}
key() { bash tools/native_cache_key.sh; }
package() { bash tools/package_native_assets.sh; }

export TARGET=x86_64-unknown-linux-gnu ARTIFACT=first RUNNER_TEMP="$root"
export NATIVE_CACHE_DIR="$root/cache"
echo license > packages/flutter_servo/LICENSE
echo source > packages/flutter_servo/rust/src/lib.rs
commit packages tools
first="$(git rev-parse HEAD)"
initial="$(key)"
export NATIVE_CACHE_KEY="$initial"
[[ "$(TARGET=aarch64-unknown-linux-gnu key)" != "$initial" ]]
[[ "$(ImageOS=other key)" != "$initial" ]]
profile="$root/servo-native/$TARGET/release"
mkdir -p "$profile"
lib=librust_lib_flutter_servo.so
echo 'void flutter_servo_session_new(void) {}' | cc -shared -fPIC -x c - -o "$profile/$lib"
package

echo dart > app.dart
commit app.dart
[[ "$(key)" == "$initial" ]]
mv "$profile" "$root/offline"
export ARTIFACT=second NATIVE_CACHE_HIT=true
package
(cd dist && sha256sum -c second.tar.gz.sha256)
info="$(tar -xOf dist/second.tar.gz ./BUILD_INFO.txt)"
grep -Fx "Compiled at: $first" <<< "$info"
grep -Fx "Commit: $(git rev-parse HEAD)" <<< "$info"
echo change >> packages/flutter_servo/rust/src/lib.rs
commit packages
[[ "$(key)" != "$initial" ]]
if NATIVE_CACHE_KEY="$(key)" package 2>error; then exit 1; fi
grep -q 'key mismatch' error
echo corrupt >> "$NATIVE_CACHE_DIR/$lib"
if package 2>error; then exit 1; fi
grep -q 'checksum mismatch' error

# Exercise the Windows layout with fixture DLLs and POSIX paths.
cygpath() { echo "$2"; }
export -f cygpath
export TARGET=x86_64-pc-windows-msvc ARTIFACT=windows NATIVE_CACHE_HIT=false
NATIVE_CACHE_KEY="$(key)"
profile="$root/servo-native/$TARGET/release"
angle="$profile/build/mozangle-fixture/out"
mkdir -p "$angle"
echo servo > "$profile/rust_lib_flutter_servo.dll"
echo egl > "$angle/libEGL.dll"
echo gles > "$angle/libGLESv2.dll"
package
mv "$profile" "$root/windows-offline"
NATIVE_CACHE_HIT=true package
tar -xOf dist/windows.tar.gz ./libGLESv2.dll | grep -Fx gles
echo 'Native cache checks passed'
