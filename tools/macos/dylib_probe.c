// Verifies the flutter_servo dylib loads and exports the full public FFI
// surface. This is the cheapest possible "is the binary healthy" check:
// RTLD_NOW forces every dependency to resolve and all static initializers
// (SpiderMonkey tables, etc.) to run, without touching the GPU.
//
// Build: clang -O0 -o dylib_probe dylib_probe.c
// Usage: ./dylib_probe [path-to-librust_lib_flutter_servo.dylib]
#include <dlfcn.h>
#include <stdio.h>

static const char *kSyms[] = {
    "flutter_servo_control_event_free",
    "flutter_servo_frame_free",
    "flutter_servo_session_blur_webview",
    "flutter_servo_session_control_response",
    "flutter_servo_session_focus_webview",
    "flutter_servo_session_free",
    "flutter_servo_session_get_navigation_state",
    "flutter_servo_session_go_back",
    "flutter_servo_session_go_forward",
    "flutter_servo_session_is_animating",
    "flutter_servo_session_load_progress",
    "flutter_servo_session_new",
    "flutter_servo_session_new_with_user_agent",
    "flutter_servo_session_notify_key_event",
    "flutter_servo_session_notify_mouse_button",
    "flutter_servo_session_notify_mouse_leave_viewport",
    "flutter_servo_session_notify_mouse_move",
    "flutter_servo_session_notify_mouse_wheel",
    "flutter_servo_session_paint",
    "flutter_servo_session_poll",
    "flutter_servo_session_reload",
    "flutter_servo_session_render_frame",
    "flutter_servo_session_render_rgba",
    "flutter_servo_session_select_tab",
    "flutter_servo_session_set_html",
    "flutter_servo_session_set_url",
    "flutter_servo_session_set_viewport_scale",
    "flutter_servo_session_set_wake_callback",
    "flutter_servo_session_take_control_event",
    NULL,
};

int main(int argc, char **argv) {
  const char *path =
      (argc > 1) ? argv[1] : "librust_lib_flutter_servo.dylib";
  printf("== dylib probe ==\npath: %s\n", path);
  fflush(stdout);
  void *h = dlopen(path, RTLD_NOW);
  if (!h) {
    printf("DLOPEN_FAILED: %s\n", dlerror());
    return 1;
  }
  printf("dlopen OK (RTLD_NOW: all deps resolved, static initializers ran)\n");
  int bare = 0, underscored = 0, missing = 0;
  char usym[256];
  for (int i = 0; kSyms[i]; i++) {
    void *p = dlsym(h, kSyms[i]);
    if (p) {
      bare++;
      continue;
    }
    snprintf(usym, sizeof(usym), "_%s", kSyms[i]);
    p = dlsym(h, usym);
    if (p) {
      underscored++;
      continue;
    }
    missing++;
    printf("  MISSING: %s\n", kSyms[i]);
  }
  printf("symbols: %d direct, %d underscored, %d missing (total %d)\n", bare,
         underscored, missing, bare + underscored + missing);
  dlclose(h);
  printf("dlclose OK\n");
  return missing ? 2 : 0;
}