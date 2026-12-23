# Embedding demos

Run the existing browser example, then open **Embedding demos** (the flask icon
beside bookmarks). All five examples use the same native Servo surface. Their
HTML lives in `packages/flutter_servo/example/assets/demos/` and can also be
opened in another browser for comparison. Switch to the phone viewport to test
responsive content. Android defaults to WebView and offers a [Servo preview](android-servo.md); see
[backend selection](backends.md).

| Demo | Test |
| --- | --- |
| Login / consent | Type a fictional display name, Tab to Continue, allow or deny consent, reset. Verify focus and DOM updates. No credentials or authentication. |
| License notices | Search, clear the filter, expand notices, select and copy text. Notices are fictional, not a license inventory. |
| Documentation | Follow anchors, scroll, select code, type scratch notes, expand troubleshooting. Entirely offline. |
| Video playback | Choose MP4 or WebM, explicitly play, pause, seek and resize. Inspect capability hints, media events and errors. Requires network access. |
| HTML controls | Edit a postcard caption, choose tinted stock, hover over the image, and select local photos. After editing, choose **Leave editor**, then **Stay** or **Leave**. See [desktop limitations](kiosk.md#desktop-form-controls). |

## Authentication boundary

The consent example is a local interaction fixture, **not an OAuth client**.
It makes no authentication requests and stores no credentials. Real native-app
OAuth should use an external user agent with authorization code + PKCE, verified
state, and an exactly validated redirect. Embedded authorization is disallowed
by [RFC 8252, section 8.12](https://www.rfc-editor.org/rfc/rfc8252#section-8.12).
A production example needs a registered client, redirect integration and a
system-browser launch path; do not turn this mock into a password collector.

## Media boundary

The player tests HTML media behavior, not a Flutter video plugin. It loads MDN's
flower sample (see [MDN video documentation](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/video)).
The current Servo dependency disables default features and does not enable
`media-gstreamer`; actual playback may therefore be unavailable. This demo does
not silently enable that backend or introduce its packaging dependencies.
`canPlayType` is only a hint: successful playback requires advancing frames,
working pause/seek, and an absence of media errors. Test media support separately
on each target. DRM, audio output, fullscreen and hardware decoding are not
validated by these fixtures.

## Verification

From `packages/flutter_servo/example`, run:

```sh
flutter test test/browser_page_test.dart
```

Widget tests verify that every menu choice loads its bundled HTML through the
native method channel at a phone width, alongside existing browser tests. They
mock the native renderer and do not prove JavaScript, video decoding, texture
presentation or real authentication. Perform the interactions above on-device,
including switching demos while media is active and closing the app afterward.

## Desktop Shortcuts

- Ctrl+L, Ctrl+K, Alt+D, or F6 selects the address bar.
- Ctrl+R or F5 reloads the page.
- Alt+Left and Alt+Right go back and forward.
- Ctrl+D toggles the current page's bookmark.
- Ctrl+Plus, Ctrl+Minus, and Ctrl+0 adjust and reset page zoom.
- F12 toggles the JavaScript console on Linux and Windows.

The console shows the active tab's recent page messages, including warnings
and errors logged before you opened it. Try `console.warn("Heads up"); document.title`
and press Enter. The warning and the title should appear on separate lines.
Use Up and Down to recall commands, or Escape to close the prompt.

Commands run in the page itself. Only execute code you trust. This is a
console, not a full DevTools inspector. Build the native library from the same
revision as the example to enable it.

## Browser Window Captures

On Linux, build the example, then run the capture helper from the repository
root. It requires Xvfb, `xvfb-run`, `xdotool`, and ImageMagick's `import`.

```bash
bundle=packages/flutter_servo/example/build/linux/x64/release/bundle
bash tools/capture_browser_window.sh "$bundle/flutter_servo_example" build/rendering.png
bash tools/capture_browser_window.sh "$bundle/flutter_servo_example" docs/screenshots/cbc.png https://www.cbc.ca/
```

Use `build/linux-gtk4/x64/release/bundle` under the example for GTK4. The
default serves a local HTML fixture with CSS Grid, Flexbox, transforms, and
SVG. It requires Python 3 and ImageMagick's `magick` or `convert` and fails unless the
captured frame contains all three expected color markers. This catches blank
or missing content, but does not verify layout geometry. Passing a URL
skips the marker check for marketing captures of external pages. Both
modes capture only the launched browser window.

Keep screenshots intended for publication under `docs/screenshots/`.
Run `git lfs install` before staging them; PNGs in that directory are tracked
with Git LFS. Local rendering test output can stay under `build/`.

## Screen Reader Testing

On desktop, Servo's AccessKit tree is projected into Flutter semantics as
headings, text, and links. This first pass flattens nodes into document order.
The pinned Servo version has limited form-control semantics and implements
click as its only accessibility action.

Try the Documentation demo with NVDA on Windows or Orca on Linux. Navigate
from the toolbar into **Web content**, read a heading and paragraph, and
activate a link. Navigate to a different page and check that the old content
disappears from the tree.
