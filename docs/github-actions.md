# GitHub Browser Builds

**Browser CI** runs on pushes, pull requests, and manual runs. It builds the
Servo native libraries on cache misses for Linux x64, Linux ARM64, and Windows x64. The widget tests
use the Linux library, and each browser bundle uses the library for its
platform. Each consumer checks the archive checksum and source commit before
bundling it. After the shared checks pass, CI builds the example browser.
All bundles contain the login, licenses, documentation, video, and controls demos. Linux
uploads a tarball, RPM, and DEB for each GTK variant. Windows uploads a ZIP. Downloads appear under
the run's **Artifacts** section and are retained for 14 days.

The native archives are also available to embedders in the **Browser CI** run.
Use **Servo Native Assets** for a standalone manual build or a `native-v*` tag.

**Android Debug APKs** runs independently on Android, shared Dart, and example
changes or by manual dispatch. Its artifacts are available for 14 days:

- `browser-webview-debug.apk` is the full example browser using Android WebView.
- `servo-preview-arm64-debug.apk` is the [local HTML preview](android-servo.md)
  using the checksum-verified Servo AAR, not the full browser.

Run `bash tools/build_android_debug.sh webview` or
`bash tools/build_android_debug.sh servo` locally on Linux. CI checks APK
contents, not on-device behavior. Neither APK is published on release tags.

The GTK3 build uses standard Flutter stable on `ubuntu-latest`. The GTK4 build
uses the public Flutter GTK4 fork and precompiled engine artifacts:

- Flutter fork revision: `dbffa60d521e3c3a9580b47df00fcd4875d493a8`
- Flutter fork framework version: `3.51.0-0.0.pre` (CI-local tag on that revision)
- Prebuilt engine: `89573e968cbf3febdf4f07189cc2bef6cbef830b`
- FVM: `4.2.0`
- Runner: Ubuntu 26.04, x86_64

When updating the fork pin, update the framework version and engine artifact
ID together. The local tag makes Flutter report an explicit framework version
instead of inferring one from whatever tags the checkout has. The engine ID
is a download key, not a Git commit; Flutter may warn that its commit date
is unavailable. CI verifies the framework version and engine ID separately.

Ubuntu 26.04 is a [supported GitHub-hosted runner label](https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job).
Some versions of actionlint still require ignoring its unknown-label warning
for this runner when validating locally.

No local Flutter/Servo/Surfman checkout is required on the runner. The package's
Rust toolchain and public Servo/Surfman pins remain authoritative. Native build
jobs install Python 3.11 for Servo's generated bindings and compile Rust in
release mode. Common Flutter assets use Flutter's usual storage; the custom
storage URL is scoped to the engine setup.

The engine installer verifies debug/profile/release archive contents and GTK
linkage. The bundle check requires AOT assets, the selected GTK version, the native Servo entry
point, and resolved ELF dependencies. A native probe exercises local HTML,
Unicode composition, context menus, and stale-response rejection under Xvfb
without screenshots.

GTK3 and GTK4 packages install side by side as `flutter-servo-browser-gtk3`
and `flutter-servo-browser-gtk4`, each with a command and desktop entry. RPMs
store their private bundles under `/usr/lib64` and DEBs under `/usr/lib`.
Packaging rewrites build-tree RUNPATHs in a temporary copy and derives system
dependencies from the binaries. The packages require distributions with system
libraries compatible with their build runner. The GTK3 example tries
[GPU sharing on Wayland](linux.md#gpu-transfer); Xvfb checks use software GL.

Build packages locally from existing release bundles:

```bash
bash tools/build_browser_rpm.sh --gtk gtk3 --version 0.1.0
bash tools/build_browser_deb.sh --gtk gtk4 --version 0.1.0
```

RPM packaging requires an x86_64 Linux host with `rpm` and `rpmbuild`. DEB
packaging requires Debian or Ubuntu x86_64 with `dpkg-dev` and the system
libraries used by the bundle. Both require `patchelf` and `binutils`. Use
`--bundle-dir` and `--out-dir` to select other paths.

`v*` tags trigger **Browser Release**, which runs the same Flutter, Rust, and
packaging checks as CI before building the Linux and Windows bundles and both
GTK variants' RPMs and DEBs. The release workflow can also
be run manually with an existing tag. It resolves the tag once, tests and
builds that commit, and verifies that the tag still names that commit before
publishing. Build provenance records the checked-out commit, including when a
manual release targets a tag different from the workflow's branch.

The browser and embedding package use the checked-in MIT licenses. No
repository license variable is needed to publish a release.

## Compiled library cache

CI and release workflows reuse the finished Linux shared library or Windows
DLL plus both ANGLE DLLs. The exact key includes the target, runner image
family, Rust flags, tracked Rust tree (including lockfile, toolchain and
vendored dependencies), Cargo configuration and build scripts. Dart-only
changes do not invalidate it. To force a rebuild after a system toolchain
change, bump the key prefix in `tools/native_cache_key.sh`.

On a hit, the job skips toolchain setup and compilation, verifies the binary
checksums and creates a fresh archive with the current license and version.
`BUILD_INFO.txt` records the packaging commit and the original compilation
commit. If verification fails, delete the affected `servo-binary-` entry in
Actions > Caches and rerun the job.

[GitHub cache scope](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching#restrictions-for-accessing-a-cache)
still applies. Branches and tags can reuse a warm default-branch cache, not
arbitrary sibling branches. Concurrent cold runs can each compile Servo.

## Dart Package Releases

Use the same tested commit for all three tags. For 0.3.0:

1. Check the package version and changelog. Run `flutter pub publish --dry-run`
   in `packages/flutter_servo`. Review all warnings; the two exact Flutter Rust
   Bridge pins are intentional because the generated bridge needs a matching runtime.
2. After Browser CI passes, push `native-v0.3.0`. Verify the three GitHub
   release archives and checksums, then build a clean consumer with the tag.
3. Push `v0.3.0` for the browser bundles. Check the release jobs and assets.
4. Push `dart-v0.3.0` last. The publish workflow checks the version and uses
   the `pub.dev` environment and the `dart-v{{version}}` trusted publisher.

The package builds Servo from source by default. Set `prebuilt_native_tag`
to use a matching GitHub release without Cargo, as described in
[Native Servo Builds](native-builds.md).

Workflow files are in `.github/workflows/`; they run when this repository is
hosted or mirrored on GitHub with Actions enabled. No remote workflow has been
dispatched by adding these files locally.
