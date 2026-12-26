#include "rust_render_bridge.h"

#include <dlfcn.h>
#include <glib.h>

#include "../native/servo_api.h"

namespace {

using FlutterServoFrameFreeFn = decltype(flutter_servo::ServoApi::frame_free);

struct RustFrameOwner {
  void* frame;
  FlutterServoFrameFreeFn free_frame;
};

void release_rust_frame(gpointer data) {
  auto* owner = static_cast<RustFrameOwner*>(data);
  owner->free_frame(owner->frame);
  g_free(owner);
}

template <typename T>
T resolve_symbol(void* handle, const char* name) {
  return reinterpret_cast<T>(dlsym(handle, name));
}

void* open_runtime(const char* path) {
  // Raster-thread GBytes destructors can call frame_free after the bridge
  // closes its loader reference. Keep the Rust runtime mapped until exit.
  return dlopen(path, RTLD_LAZY | RTLD_LOCAL | RTLD_NODELETE);
}

gchar* resolve_library_path() {
  Dl_info info = {};
  if (dladdr(reinterpret_cast<void*>(&resolve_library_path), &info) == 0 ||
      info.dli_fname == nullptr) {
    return nullptr;
  }

  g_autofree gchar* current_path = g_strdup(info.dli_fname);
  g_autofree gchar* current_dir = g_path_get_dirname(current_path);
  return g_build_filename(current_dir, "librust_lib_flutter_servo.so", nullptr);
}

}  // namespace

struct _RustRenderBridge : flutter_servo::ServoApi {
  void* handle = nullptr;
};

RustRenderBridge* rust_render_bridge_new() {
  auto* bridge = new RustRenderBridge();
  auto load = [bridge](void* module) {
    return bridge->LoadSymbols(
        [module](const char* name) { return dlsym(module, name); }, true);
  };
  if (!load(RTLD_DEFAULT)) return bridge;
  g_autofree gchar* path = resolve_library_path();
  if (!path || !(bridge->handle = open_runtime(path))) {
    g_warning("flutter_servo: cannot open Rust library: %s", path ? dlerror() : "no path");
    delete bridge;
    return nullptr;
  }
  if (const char* missing = load(bridge->handle)) {
    g_warning("flutter_servo: missing %s", missing);
    rust_render_bridge_free(bridge);
    return nullptr;
  }
  return bridge;
}

bool rust_render_bridge_supports_paint(RustRenderBridge* self) {
  return self && self->paint;
}

bool rust_render_bridge_paint(RustRenderBridge* self, RustRenderSessionHandle session,
                              uint32_t width, uint32_t height) {
  return self && session && self->paint && self->paint(session, width, height);
}

gchar* rust_render_bridge_take_control_event(RustRenderBridge* self,
                                            RustRenderSessionHandle session) {
  if (!self || !session || !self->take_control_event || !self->control_event_free) {
    return nullptr;
  }
  char* event = self->take_control_event(session);
  gchar* copy = g_strdup(event);
  if (event) self->control_event_free(event);
  return copy;
}

bool rust_render_bridge_control_response(RustRenderBridge* self,
                                         RustRenderSessionHandle session,
                                         const char* response) {
  return self && session && self->control_response &&
         self->control_response(session, response);
}

int rust_render_bridge_wake_fd(RustRenderBridge* self,
                               RustRenderSessionHandle session) {
  return self != nullptr && self->wake_fd != nullptr && session != nullptr
             ? self->wake_fd(session) : -1;
}

void rust_render_bridge_free(RustRenderBridge* self) {
  if (self == nullptr) {
    return;
  }

  if (self->handle != nullptr) {
    dlclose(self->handle);
  }
  delete self;
}

RustRenderSessionHandle rust_render_bridge_create_session(
    RustRenderBridge* self,
    const char* http_proxy_uri,
    const char* https_proxy_uri,
    const char* no_proxy, const char* user_agent) {
  if (self == nullptr || self->session_new == nullptr) {
    g_warning("flutter_servo: rust bridge cannot create session");
    return nullptr;
  }
  if (user_agent) {
    auto create = self->session_new_with_user_agent;
    if (!create) g_warning("User-agent override requires a newer Servo library");
    return create ? create(http_proxy_uri, https_proxy_uri, no_proxy, user_agent) : nullptr;
  }
  RustRenderSessionHandle session =
      self->session_new(http_proxy_uri, https_proxy_uri, no_proxy);
  if (session == nullptr) {
    g_warning("flutter_servo: Rust session creation returned null");
  } else {
    g_message("flutter_servo: Rust session created");
  }
  return session;
}

void rust_render_bridge_destroy_session(RustRenderBridge* self,
                                        RustRenderSessionHandle session) {
  if (self == nullptr || self->session_free == nullptr || session == nullptr) {
    return;
  }
  self->session_free(session);
}

void rust_render_bridge_set_viewport_scale(RustRenderBridge* self,
    RustRenderSessionHandle session, float display_scale, float page_zoom) {
  if (self != nullptr && self->set_viewport_scale != nullptr && session != nullptr) {
    self->set_viewport_scale(session, display_scale, page_zoom);
  }
}

bool rust_render_bridge_set_url(RustRenderBridge* self,
                                RustRenderSessionHandle session,
                                const char* url) {
  return self != nullptr && self->set_url != nullptr &&
         session != nullptr && self->set_url(session, url);
}

bool rust_render_bridge_set_html(RustRenderBridge* self,
                                 RustRenderSessionHandle session,
                                 const char* html) {
  return self != nullptr && self->set_html != nullptr &&
         session != nullptr && self->set_html(session, html);
}

bool rust_render_bridge_select_tab(RustRenderBridge* self, void* session, uint64_t id, bool close_previous) {
  if (!self || !session) return false;
  auto select = self->select_tab;
  return select && select(session, id, close_previous);
}

bool rust_render_bridge_go_back(RustRenderBridge* self,
                                RustRenderSessionHandle session) {
  return self != nullptr && self->go_back != nullptr &&
         session != nullptr && self->go_back(session);
}

bool rust_render_bridge_go_forward(RustRenderBridge* self,
                                   RustRenderSessionHandle session) {
  return self != nullptr && self->go_forward != nullptr &&
         session != nullptr && self->go_forward(session);
}

bool rust_render_bridge_reload(RustRenderBridge* self,
                               RustRenderSessionHandle session) {
  return self != nullptr && self->reload != nullptr &&
         session != nullptr && self->reload(session);
}

bool rust_render_bridge_is_animating(RustRenderBridge* self,
                                     RustRenderSessionHandle session) {
  return self != nullptr && self->is_animating != nullptr &&
         session != nullptr && self->is_animating(session);
}

uint8_t rust_render_bridge_load_progress(RustRenderBridge* self,
                                         RustRenderSessionHandle session) {
  return self != nullptr && self->load_progress != nullptr &&
                 session != nullptr
             ? self->load_progress(session)
             : 2;
}

bool rust_render_bridge_poll(RustRenderBridge* self,
                             RustRenderSessionHandle session) {
  return self != nullptr && self->poll != nullptr &&
         session != nullptr && self->poll(session);
}

bool rust_render_bridge_get_navigation_state(
    RustRenderBridge* self,
    RustRenderSessionHandle session,
    char* url_out,
    size_t url_out_len,
    bool* can_go_back_out,
    bool* can_go_forward_out) {
  return self != nullptr && self->navigation_state != nullptr &&
         session != nullptr &&
         self->navigation_state(session, url_out, url_out_len,
                                            can_go_back_out, can_go_forward_out);
}

bool rust_render_bridge_notify_mouse_move(RustRenderBridge* self,
                                          RustRenderSessionHandle session,
                                          int32_t x,
                                          int32_t y) {
  return self != nullptr && self->mouse_move != nullptr &&
         session != nullptr && self->mouse_move(session, x, y);
}

bool rust_render_bridge_notify_mouse_button(RustRenderBridge* self,
                                            RustRenderSessionHandle session,
                                            int32_t x,
                                            int32_t y,
                                            uint8_t button,
                                            bool is_down) {
  return self != nullptr && self->mouse_button != nullptr &&
         session != nullptr &&
         self->mouse_button(session, x, y, button, is_down);
}

bool rust_render_bridge_notify_mouse_leave_viewport(
    RustRenderBridge* self,
    RustRenderSessionHandle session) {
  return self != nullptr && self->mouse_leave != nullptr &&
         session != nullptr && self->mouse_leave(session);
}

bool rust_render_bridge_notify_mouse_wheel(RustRenderBridge* self,
                                           RustRenderSessionHandle session,
                                           int32_t x,
                                           int32_t y,
                                           int32_t delta_x,
                                           int32_t delta_y) {
  return self != nullptr && self->mouse_wheel != nullptr &&
         session != nullptr &&
         self->mouse_wheel(session, x, y, delta_x, delta_y);
}

bool rust_render_bridge_notify_key_event(RustRenderBridge* self,
                                         RustRenderSessionHandle session,
                                         const char* key_label,
                                         const char* character,
                                         bool is_down) {
  return self != nullptr && self->key_event != nullptr &&
         session != nullptr &&
         self->key_event(session, key_label, character, is_down);
}

bool rust_render_bridge_focus_webview(RustRenderBridge* self,
                                      RustRenderSessionHandle session) {
  return self != nullptr && self->focus != nullptr &&
         session != nullptr && self->focus(session);
}

bool rust_render_bridge_blur_webview(RustRenderBridge* self,
                                     RustRenderSessionHandle session) {
  return self != nullptr && self->blur != nullptr &&
         session != nullptr && self->blur(session);
}

bool rust_render_bridge_render_session(RustRenderBridge* self,
                                       RustRenderSessionHandle session,
                                       uint32_t width,
                                       uint32_t height,
                                       uint8_t* out_buffer,
                                       size_t out_len) {
  const bool ok = self != nullptr && self->render_rgba != nullptr &&
                  session != nullptr &&
                  self->render_rgba(session, width, height, out_buffer, out_len);
  if (!ok) {
    g_warning("flutter_servo: Rust session render failed for %ux%u", width, height);
  }
  return ok;
}

GBytes* rust_render_bridge_render_frame(RustRenderBridge* self,
                                        RustRenderSessionHandle session,
                                        uint32_t width,
                                        uint32_t height) {
  if (self == nullptr || self->render_frame == nullptr ||
      self->frame_free == nullptr || session == nullptr) {
    return nullptr;
  }
  const uint8_t* data = nullptr;
  size_t len = 0;
  void* frame =
      self->render_frame(session, width, height, &data, &len);
  const size_t expected_len = static_cast<size_t>(width) * height * 4;
  if (frame == nullptr || data == nullptr || len != expected_len) {
    if (frame != nullptr) {
      self->frame_free(frame);
    }
    return nullptr;
  }
  auto* owner = g_new(RustFrameOwner, 1);
  owner->frame = frame;
  owner->free_frame = self->frame_free;
  return g_bytes_new_with_free_func(data, len, release_rust_frame, owner);
}

bool rust_render_bridge_supports_owned_frames(RustRenderBridge* self) {
  return self != nullptr && self->render_frame != nullptr &&
         self->frame_free != nullptr;
}
