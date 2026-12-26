// Headless functional smoke test for the flutter_servo macOS dylib.
//
// Drives a full Servo session through the public C ABI without a Flutter
// host: create -> load HTML -> paint -> export RGBA -> pixel-verify ->
// re-navigate -> resize -> query state -> input events -> teardown.
//
// Rendering uses whatever OpenGL the platform provides. On GPU-less Macs
// (VMs, headless CI) macOS falls back to "Apple Software Renderer" with a
// GL 4.1 core context: slow, but pixel-accurate, which is all a correctness
// probe needs. Exits non-zero if any phase fails, so it can gate CI.
//
// Build: clang -O0 -o session_probe session_probe.c
// Usage: ./session_probe [path-to-librust_lib_flutter_servo.dylib]
#include <dlfcn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef void *(*fn_session_new)(const char *, const char *, const char *);
typedef bool (*fn_set_html)(void *, const char *);
typedef bool (*fn_poll)(const void *);
typedef bool (*fn_paint)(void *, unsigned, unsigned);
typedef bool (*fn_render_rgba)(void *, unsigned, unsigned, unsigned char *,
                               size_t);
typedef bool (*fn_is_animating)(const void *);
typedef uint8_t (*fn_load_progress)(const void *);
typedef bool (*fn_navigation_state)(const void *, char *, size_t, bool *,
                                    bool *);
typedef bool (*fn_mouse_move)(void *, int32_t, int32_t);
typedef bool (*fn_key_event)(void *, const char *, const char *, bool);
typedef bool (*fn_viewport_scale)(void *, float, float);
typedef void (*fn_session_free)(void *);

struct Api {
  fn_session_new session_new;
  fn_set_html set_html;
  fn_poll poll;
  fn_paint paint;
  fn_render_rgba render_rgba;
  fn_is_animating is_animating;
  fn_load_progress load_progress;
  fn_navigation_state navigation_state;
  fn_mouse_move mouse_move;
  fn_key_event key_event;
  fn_viewport_scale viewport_scale;
  fn_session_free session_free;
};

static int g_failures = 0;

static void Check(bool ok, const char *what) {
  printf("  [%s] %s\n", ok ? "PASS" : "FAIL", what);
  if (!ok) g_failures++;
}

static void *Resolve(void *h, const char *name) {
  void *p = dlsym(h, name);
  if (!p) {
    char us[128];
    snprintf(us, sizeof us, "_%s", name);
    p = dlsym(h, us);
  }
  return p;
}

// Solid-background pages with no text, so corner sampling is unambiguous.
static const char *kRedPage =
    "<!doctype html><html><head><style>html,body{margin:0;height:100%;"
    "background:#ff0000}</style></head><body></body></html>";
static const char *kBluePage =
    "<!doctype html><html><head><style>html,body{margin:0;height:100%;"
    "background:#0000ff}</style></head><body></body></html>";

// Renders until a frame is available (bounded retries), exports it, and
// verifies sampled pixels match the expected solid background (RGBA, with
// per-channel tolerance for renderer dithering).
static void RenderAndVerify(void *s, const struct Api *api, unsigned w,
                            unsigned h, uint8_t er, uint8_t eg, uint8_t eb,
                            const char *label) {
  size_t len = (size_t)w * h * 4;
  unsigned char *buf = calloc(len, 1);
  if (!buf) {
    Check(false, label);
    printf("    (calloc failed)\n");
    return;
  }
  bool got_frame = false;
  for (int i = 0; i < 100 && !got_frame; i++) {
    api->poll(s);
    if (api->paint(s, w, h) && api->render_rgba(s, w, h, buf, len)) {
      got_frame = true;
      break;
    }
    usleep(100 * 1000);
  }
  if (!got_frame) {
    Check(false, label);
    printf("    (no frame within 10s)\n");
    free(buf);
    return;
  }
  // Sample 5 points: four inset corners + center.
  static const unsigned kXs[5] = {10, 0, 10, 0, 0};  // 0 => w-11 filled below
  static const unsigned kYs[5] = {10, 10, 0, 0, 0};  // 0 => h-11 / h/2 below
  unsigned xs[5], ys[5];
  for (int k = 0; k < 5; k++) {
    xs[k] = kXs[k] ? kXs[k] : w - 11;
    ys[k] = kYs[k] ? kYs[k] : (k == 4 ? h / 2 : h - 11);
  }
  bool ok = true;
  for (int k = 0; k < 5 && ok; k++) {
    const unsigned char *p = buf + ((size_t)ys[k] * w + xs[k]) * 4;
    int dr = abs((int)p[0] - (int)er);
    int dg = abs((int)p[1] - (int)eg);
    int db = abs((int)p[2] - (int)eb);
    if (dr > 16 || dg > 16 || db > 16 || p[3] != 255) {
      printf("    sample (%u,%u): got %02x%02x%02x%02x want ~%02x%02x%02xff\n",
             xs[k], ys[k], p[0], p[1], p[2], p[3], er, eg, eb);
      ok = false;
    }
  }
  Check(ok, label);
  free(buf);
}

int main(int argc, char **argv) {
  const char *dylib =
      (argc > 1) ? argv[1] : "librust_lib_flutter_servo.dylib";
  printf("== macOS headless session probe ==\ndylib: %s\n", dylib);
  fflush(stdout);

  void *h = dlopen(dylib, RTLD_NOW);
  if (!h) {
    printf("DLOPEN_FAILED: %s\n", dlerror());
    return 1;
  }
  printf("dlopen: OK\n");

  struct Api api;
  memset(&api, 0, sizeof api);
  api.session_new = (fn_session_new)Resolve(h, "flutter_servo_session_new");
  api.set_html = (fn_set_html)Resolve(h, "flutter_servo_session_set_html");
  api.poll = (fn_poll)Resolve(h, "flutter_servo_session_poll");
  api.paint = (fn_paint)Resolve(h, "flutter_servo_session_paint");
  api.render_rgba =
      (fn_render_rgba)Resolve(h, "flutter_servo_session_render_rgba");
  api.is_animating =
      (fn_is_animating)Resolve(h, "flutter_servo_session_is_animating");
  api.load_progress =
      (fn_load_progress)Resolve(h, "flutter_servo_session_load_progress");
  api.navigation_state =
      (fn_navigation_state)Resolve(h, "flutter_servo_session_get_navigation_state");
  api.mouse_move =
      (fn_mouse_move)Resolve(h, "flutter_servo_session_notify_mouse_move");
  api.key_event =
      (fn_key_event)Resolve(h, "flutter_servo_session_notify_key_event");
  api.viewport_scale =
      (fn_viewport_scale)Resolve(h, "flutter_servo_session_set_viewport_scale");
  api.session_free =
      (fn_session_free)Resolve(h, "flutter_servo_session_free");
  if (!api.session_new || !api.set_html || !api.poll || !api.paint ||
      !api.render_rgba || !api.is_animating || !api.load_progress ||
      !api.navigation_state || !api.mouse_move || !api.key_event ||
      !api.viewport_scale || !api.session_free) {
    printf("SYMBOLS_MISSING\n");
    dlclose(h);
    return 2;
  }
  printf("symbols: OK (12 resolved)\n");

  // Phase 1: session creation + first document, pixel-verified.
  printf("phase 1: session create + red page\n");
  void *s = api.session_new(NULL, NULL, NULL);
  if (!s) {
    printf("  [FAIL] session_new returned NULL (engine init failed)\n");
    dlclose(h);
    return 3;
  }
  Check(api.set_html(s, kRedPage), "set_html(red)");
  RenderAndVerify(s, &api, 640, 360, 0xff, 0x00, 0x00, "frame 640x360 is red");

  // Phase 2: navigation (document replacement) — pixels must change.
  printf("phase 2: navigate to blue page\n");
  Check(api.set_html(s, kBluePage), "set_html(blue)");
  RenderAndVerify(s, &api, 640, 360, 0x00, 0x00, 0xff, "frame 640x360 is blue");

  // Phase 3: resize — paint() with a new FrameSize drives the resize.
  printf("phase 3: resize to 320x180\n");
  RenderAndVerify(s, &api, 320, 180, 0x00, 0x00, 0xff, "frame 320x180 is blue");

  // Phase 4: state queries.
  printf("phase 4: queries\n");
  char url[512];
  bool can_back = false, can_fwd = false;
  url[0] = '\0';
  bool ns_ok =
      api.navigation_state(s, url, sizeof url, &can_back, &can_fwd);
  printf("  navigation_state: ok=%d url=\"%s\" back=%d forward=%d\n", ns_ok,
         url, (int)can_back, (int)can_fwd);
  printf("  load_progress: %u\n", (unsigned)api.load_progress(s));
  printf("  is_animating: %d\n", (int)api.is_animating(s));
  Check(ns_ok, "get_navigation_state");

  // Phase 5: input events (delivery asserted; no page reaction checked).
  printf("phase 5: input events\n");
  Check(api.mouse_move(s, 100, 100), "notify_mouse_move");
  Check(api.key_event(s, "a", "a", true), "notify_key_event(down)");
  Check(api.key_event(s, "a", "a", false), "notify_key_event(up)");
  Check(api.viewport_scale(s, 1.0f, 1.0f), "set_viewport_scale(1,1)");

  // Phase 6: teardown.
  printf("phase 6: teardown\n");
  api.session_free(s);
  printf("  session freed\n");
  dlclose(h);
  printf("dlclose: OK\n");

  printf("RESULT: %s (%d failure%s)\n",
         g_failures == 0 ? "ALL PASS" : "FAILURES", g_failures,
         g_failures == 1 ? "" : "s");
  return g_failures == 0 ? 0 : 4;
}