#!/usr/bin/env bash
set -euo pipefail

: "${TARGET:?Set the Cargo target triple}"
: "${RUNNER_TEMP:?Set the Cargo build root parent}"
: "${ARTIFACT:?Set the archive basename}"

build_root="$RUNNER_TEMP"
if [[ "$TARGET" == x86_64-pc-windows-msvc ]]; then
  build_root="$(cygpath -u "$build_root")"
fi
profile="$build_root/servo-native/$TARGET/release"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
destination="${NATIVE_ASSET_DIST:-dist}"
mkdir -p "$destination"

case "$TARGET" in
  x86_64-unknown-linux-gnu|aarch64-unknown-linux-gnu)
    libraries=(librust_lib_flutter_servo.so)
    ;;
  x86_64-pc-windows-msvc)
    libraries=(rust_lib_flutter_servo.dll libEGL.dll libGLESv2.dll)
    ;;
  *) echo "Unsupported target: $TARGET" >&2; exit 1 ;;
esac

commit="$(git rev-parse HEAD)"
compiled_at="$commit"
if [[ "${NATIVE_CACHE_HIT:-}" == true ]]; then
  cache="${NATIVE_CACHE_DIR:?}"
  if [[ "$(cat "$cache/key")" != "${NATIVE_CACHE_KEY:?}" ]]; then
    echo "Native cache key mismatch for $TARGET" >&2
    exit 1
  fi
  compiled_at="$(cat "$cache/commit")"
  [[ "$compiled_at" =~ ^[0-9a-f]{40}$ ]]
  for library in "${libraries[@]}"; do
    cp "$cache/$library" "$stage/"
  done
  if ! (cd "$stage" && sha256sum "${libraries[@]}") | cmp -s - "$cache/checksums"; then
    echo "Native cache checksum mismatch for $TARGET" >&2
    exit 1
  fi
  echo "Reusing $TARGET libraries compiled at $compiled_at"
elif [[ "$TARGET" == x86_64-pc-windows-msvc ]]; then
  cp "$profile/rust_lib_flutter_servo.dll" "$stage/"
  shopt -s nullglob
  angle=()
  for out in "$profile"/build/mozangle-*/out; do
    if [[ -f "$out/libEGL.dll" && -f "$out/libGLESv2.dll" ]]; then
      angle+=("$out")
    fi
  done
  if (( ${#angle[@]} != 1 )); then
    echo 'Expected exactly one complete ANGLE DLL pair' >&2
    exit 1
  fi
  cp "${angle[0]}/libEGL.dll" "${angle[0]}/libGLESv2.dll" "$stage/"
else
  cp "$profile/${libraries[0]}" "$stage/"
  strip --strip-unneeded "$stage/${libraries[0]}"
fi

for library in "${libraries[@]}"; do
  test -s "$stage/$library"
done
if [[ "$TARGET" != x86_64-pc-windows-msvc ]]; then
  nm -D --defined-only "$stage/${libraries[0]}" | awk '
    $NF == "flutter_servo_session_new" { found = 1 }
    END { exit !found }
  '
fi

if [[ -n "${NATIVE_CACHE_DIR:-}" && "${NATIVE_CACHE_HIT:-}" != true ]]; then
  mkdir -p "$NATIVE_CACHE_DIR"
  for library in "${libraries[@]}"; do
    cp "$stage/$library" "$NATIVE_CACHE_DIR/"
  done
  (cd "$stage" && sha256sum "${libraries[@]}") > "$NATIVE_CACHE_DIR/checksums"
  echo "${NATIVE_CACHE_KEY:?}" > "$NATIVE_CACHE_DIR/key"
  echo "$commit" > "$NATIVE_CACHE_DIR/commit"
fi

printf 'Commit: %s\nTarget: %s\nCompiled at: %s\n' "$commit" "$TARGET" "$compiled_at" > "$stage/BUILD_INFO.txt"
cp packages/flutter_servo/LICENSE "$stage/LICENSE"
tar -czf "$destination/$ARTIFACT.tar.gz" -C "$stage" .
(cd "$destination" && sha256sum "$ARTIFACT.tar.gz" > "$ARTIFACT.tar.gz.sha256")
