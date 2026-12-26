#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>

namespace flutter_servo {

// Mirror rust/src/render_bridge/ffi.rs. Resolve all entries from one module.
// Load returns the first missing required export, or nullptr on success.
struct ServoApi {
  void *(*session_new)(const char *, const char *, const char *) = nullptr;
  void *(*session_new_with_user_agent)(const char *, const char *,
                                      const char *, const char *) = nullptr;
  void (*session_free)(void *) = nullptr;
  bool (*set_url)(void *, const char *) = nullptr;
  bool (*set_viewport_scale)(void *, float, float) = nullptr;
  bool (*set_html)(void *, const char *) = nullptr;
  bool (*go_back)(void *) = nullptr;
  bool (*select_tab)(void *, uint64_t, bool) = nullptr;
  bool (*go_forward)(void *) = nullptr;
  bool (*reload)(void *) = nullptr;
  bool (*is_animating)(const void *) = nullptr;
  uint8_t (*load_progress)(const void *) = nullptr;
  bool (*poll)(const void *) = nullptr;
  bool (*set_wake_callback)(const void *, void (*)(void *), void *) = nullptr;
  bool (*navigation_state)(const void *, char *, size_t, bool *,
                           bool *) = nullptr;
  bool (*mouse_move)(void *, int32_t, int32_t) = nullptr;
  bool (*mouse_button)(void *, int32_t, int32_t, uint8_t, bool) = nullptr;
  bool (*mouse_leave)(void *) = nullptr;
  bool (*mouse_wheel)(void *, int32_t, int32_t, int32_t, int32_t) = nullptr;
  bool (*key_event)(void *, const char *, const char *, bool) = nullptr;
  bool (*focus)(void *) = nullptr;
  bool (*blur)(void *) = nullptr;
  void *(*render_frame)(void *, uint32_t, uint32_t, const uint8_t **,
                        size_t *) = nullptr;
  void (*frame_free)(void *) = nullptr;
  char *(*take_control_event)(void *) = nullptr;
  void (*control_event_free)(char *) = nullptr;
  bool (*control_response)(void *, const char *) = nullptr;
  // Optional GPU shared-texture path (Windows/D3D11). Left null when
  // the loaded library predates these exports; the plugin then falls back to
  // CPU pixel readback via render_frame.
  bool (*session_shared_texture_supported)(void *) = nullptr;
  bool (*session_render_shared)(void *, uint32_t, uint32_t) = nullptr;
  using CopySharedFrame = bool (*)(void*, size_t, uint32_t, uint32_t);
  bool (*session_copy_shared_frame)(const void*, CopySharedFrame, void*) = nullptr;
  bool (*session_shared_texture_info)(void *, size_t *, uint32_t *,
                                      uint32_t *) = nullptr;
  bool (*paint)(void*, uint32_t, uint32_t) = nullptr;
  bool (*render_rgba)(void*, uint32_t, uint32_t, uint8_t*, size_t) = nullptr;
  int (*wake_fd)(const void*) = nullptr;

  template <typename Lookup>
  const char* LoadSymbols(Lookup lookup, bool legacy_linux = false) {
    const auto resolve = [&](auto& field, const char* name, bool required) {
      const auto address = lookup(name);
      static_assert(sizeof(field) == sizeof(address), "invalid ABI");
      std::memcpy(&field, &address, sizeof(field));
      return !required || field != nullptr;
    };
#define RESOLVE(field, symbol, required)                    \
    if (!resolve(field, "flutter_servo_" symbol, required)) \
      return "flutter_servo_" symbol
    RESOLVE(session_new, "session_new", true);
    RESOLVE(session_free, "session_free", true);
    RESOLVE(set_url, "session_set_url", true);
    RESOLVE(set_html, "session_set_html", true);
    RESOLVE(go_back, "session_go_back", true);
    RESOLVE(go_forward, "session_go_forward", true);
    RESOLVE(reload, "session_reload", true);
    RESOLVE(is_animating, "session_is_animating", true);
    RESOLVE(poll, "session_poll", true);
    RESOLVE(navigation_state, "session_get_navigation_state", true);
    RESOLVE(mouse_move, "session_notify_mouse_move", true);
    RESOLVE(mouse_button, "session_notify_mouse_button", true);
    RESOLVE(mouse_leave, "session_notify_mouse_leave_viewport", true);
    RESOLVE(mouse_wheel, "session_notify_mouse_wheel", true);
    RESOLVE(key_event, "session_notify_key_event", true);
    RESOLVE(focus, "session_focus_webview", true);
    RESOLVE(blur, "session_blur_webview", true);
    RESOLVE(load_progress, "session_load_progress", !legacy_linux);
    RESOLVE(set_wake_callback, "session_set_wake_callback", !legacy_linux);
    RESOLVE(render_frame, "session_render_frame", !legacy_linux);
    RESOLVE(frame_free, "frame_free", !legacy_linux);
    RESOLVE(take_control_event, "session_take_control_event", !legacy_linux);
    RESOLVE(control_event_free, "control_event_free", !legacy_linux);
    RESOLVE(control_response, "session_control_response", !legacy_linux);
    RESOLVE(session_shared_texture_supported, "session_shared_texture_supported", false);
    RESOLVE(session_render_shared, "session_render_shared", false);
    RESOLVE(session_copy_shared_frame, "session_copy_shared_frame", false);
    RESOLVE(session_shared_texture_info, "session_shared_texture_info", false);
    RESOLVE(session_new_with_user_agent, "session_new_with_user_agent", false);
    RESOLVE(select_tab, "session_select_tab", false);
    RESOLVE(set_viewport_scale, "session_set_viewport_scale", false);
    RESOLVE(paint, "session_paint", false);
    RESOLVE(render_rgba, "session_render_rgba", legacy_linux);
    RESOLVE(wake_fd, "session_wake_fd", false);
#undef RESOLVE
    return nullptr;
  }
};

}  // namespace flutter_servo
