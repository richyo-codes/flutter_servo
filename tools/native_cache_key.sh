#!/usr/bin/env bash
set -euo pipefail

: "${TARGET:?Set the Cargo target triple}"
# Hash tracked paths, modes and contents from the actual checkout, including
# the vendored ANGLE tree. Ignore generated build outputs and release labels.
inputs=(
  packages/flutter_servo/rust
  .cargo packages/.cargo packages/flutter_servo/.cargo
  .github/workflows/build-native-assets.yml
  tools/native_cache_key.sh tools/package_native_assets.sh
)
if [[ "$TARGET" == x86_64-pc-windows-msvc ]]; then
  inputs+=(tools/setup_windows.ps1)
fi
tree="$(git ls-tree HEAD -- "${inputs[@]}")"
digest="$(
  {
    printf '%s\n' "${tree:?Missing native inputs}"
    printf '%s\0' "${ImageOS:-unknown}" "${RUSTFLAGS:-}" "${CARGO_ENCODED_RUSTFLAGS:-}"
  } | sha256sum
)"
printf 'servo-binary-v1-%s-%s\n' "$TARGET" "${digest%% *}"
