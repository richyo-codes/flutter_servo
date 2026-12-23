# flutter_servo_example

Example application for the `flutter_servo` package.

Use the star to save a page. Open **Bookmarks** (Ctrl+B) to visit saved pages
or remove them with the star beside each entry. The sidebar stays open on wide
windows and closes after selection on narrow screens.

Servo blocks popup windows. If you click an HTTP(S) link that requests a new
window, the desktop example offers **Open link in new tab** when it has a recent
hover URL. Check the displayed link first: Servo doesn't provide the popup's
destination, so this opens the hovered link independently.

On Linux and Windows, HTML file inputs open the system file picker. Choose
up to 64 files for a multiple-file input. The page can read the selected
files. Linux requires a desktop session with an XDG file chooser portal.

Open **Embedding demos** (the flask icon beside bookmarks) for bundled login /
consent, license-reader, documentation, video, and HTML controls pages. See the
[demo guide](../../../docs/embedding-demos.md) for test steps and limitations.
The login flow is mock-only; video playback depends on the native media backend.

The Linux runner embeds Servo; Windows support is experimental. Android defaults
to WebView, with an optional Servo build. The package selects WKWebView on iOS, but this
example does not yet include an iOS runner. See
[backend selection](../../../docs/backends.md) for capabilities and limitations.

## Desktop tabs

On Linux and Windows, drag a tab to reorder it. Right-click a tab to open a
new tab, duplicate its page, copy its address, or close it. Closing a background
tab leaves the current page active. Duplicate and copy use the submitted
address, not a draft in the address bar.

| Shortcut | Action |
| --- | --- |
| Ctrl+T | Open a tab and focus the address bar |
| Ctrl+W or Ctrl+F4 | Close the active tab unless it is the last one |
| Ctrl+Shift+T | Reopen the most recently closed address or demo |
| Ctrl+Tab or Ctrl+PageDown | Select the next tab |
| Ctrl+Shift+Tab or Ctrl+PageUp | Select the previous tab |
| Ctrl+1 through Ctrl+8 | Select a tab by position |
| Ctrl+9 | Select the last tab |
| Ctrl+Shift+PageUp or Ctrl+Shift+PageDown | Move the active tab left or right |
| Ctrl+L | Select the address for editing |
| Escape in the address bar | Discard the draft and show the current address |
| Ctrl+Plus / Ctrl+Minus / Ctrl+0 | Zoom in, zoom out, or reset the current tab |

Each open tab keeps its own zoom and address draft. Click the zoom percentage
in the address bar to return to 100%. Hover over a link to preview its
destination in the lower left of the page.

Reopening loads the address again. It does not restore form entries, scroll
position, or navigation history.

## Android

The [Android ARM64 Servo preview](../../../docs/android-servo.md) runs this
browser with Servo. The standalone touch demo remains in `lib/android_servo.dart`.

See the [Android build and device checks](../../../docs/backends.md#android-example)
and [WebView rendering diagnostics](../../../docs/backends.md#android-rendering-diagnostics).
