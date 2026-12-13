# Third-Party Notices

The Flutter Servo WebView project is licensed under the [MIT License](LICENSE).
Third-party code retains its own licenses.

## Servo

The Linux and Windows backends embed [Servo](https://github.com/servo/servo),
a web engine distributed under the Mozilla Public License 2.0 (MPL-2.0).
The pinned dependency is a [Servo 0.9.0 fork](https://github.com/richyo-codes/servo/tree/8640f087431b3a8c8078f0415c3a6e070b0f0268)
with a WindowProxy origin lookup workaround.
See that revision for the [Servo license text](https://github.com/richyo-codes/servo/blob/8640f087431b3a8c8078f0415c3a6e070b0f0268/LICENSE),
source code, and notices for bundled components. The MIT license for the Flutter
integration does not replace those terms.

Flutter Servo WebView is an independent project and is not affiliated with or
endorsed by the Servo project. The Android and iOS fallback uses the system
WebView rather than Servo.

This notice is not an exhaustive inventory of transitive dependencies.
