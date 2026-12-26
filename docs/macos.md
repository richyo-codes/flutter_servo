# macOS backend notes

Status: **engine-level feasibility proven** (2026-12-26, see below); no
Flutter host layer yet. This document tracks what has been verified on macOS
and what remains blocked.

## 2026-12-26 — Engine-level feasibility, verified headless on a GPU-less VM

Environment: VMware VM, macOS 15.8.3 (24H241), 4 cores / 8 GB, **no GPU**
(VMware SVGA II, 3 MB VRAM, no Metal device). Debug dylib built with
`cargo build --features servo-engine` (MacPorts rustc 1.100.1), 345 MB.

Probes (see `tools/macos/`):

| Probe | Result |
| --- | --- |
| `dylib_probe` | `dlopen(RTLD_NOW)` OK; 29/29 `flutter_servo_*` exports resolve; clean `dlclose` |
| `gl_probe` | Metal: **nil**. CGL: OK — `Apple Software Renderer`, and surfman negotiates a **GL 4.1 core** context off it |
| `session_probe` | Session created in 82 ms; HTML loaded; first paint at 582 ms; RGBA export pixel-verified (a `#123456` page background round-tripped exactly as `12 34 56`); clean teardown |

Key findings:

1. **Servo renders on GPU-less macOS via Apple's software OpenGL.** The
   Flutter engine's Metal wall blocks Flutter UI presentation only —
   surfman/Servo speak OpenGL, and macOS provides a software GL 4.1 renderer
   ("Apple Software Renderer") that needs neither a GPU nor a WindowServer
   connection (verified from a non-GUI SSH session).
2. **The Flutter UI wall is scoped and understood.** On iOS,
   `GetCoreAnimationLayerClass()` (`rendering_api_selection.mm`) hard-`FML_CHECK`s
   `IsMetalAvailable()` at `FlutterView` init — the app aborts ~1.3 s after
   launch on a Metal-less host (reproduced; crash reports
   `Runner-2026-12-25-{151425,225256}.ips`). On macOS, `FlutterRenderer`
   returns nil and logs "Could not acquire Metal device." — no abort, but no
   rendering either. Either way: no on-screen pixels without Metal.
3. **Consequence:** the macOS Servo integration can be functionally
   validated headlessly (navigation, resize, input, frame export) on any Mac,
   including GPU-less VMs and CI. Only on-screen Flutter presentation
   requires real hardware — or a CI runner with a working Metal device
   (GitHub's macOS runners qualify; Flutter's own iOS-simulator CI runs
   there).

## Remaining work (not started)

- `macos/` host layer: podspec + ObjC plugin mirroring `windows/`, CPU
  `PixelBufferTexture` presentation via the existing `render_rgba` path.
- Runtime smoke of the full Flutter app (hardware-gated).
- Optional: extend `session_probe` with real-URL navigation (needs proxy
  args on `session_new`; `session_new` already accepts them).