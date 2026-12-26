#include "include/flutter_servo/flutter_servo_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <atomic>
#include <cstdio>
#include <limits>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

#include "../native/desktop_frame.h"
#include "../native/frame_mailbox.h"
#include <d3d11.h>
#include <wrl/client.h>
#include "rust_bridge.h"

namespace flutter_servo {
namespace {
using Value = flutter::EncodableValue;
using List = flutter::EncodableList;
using Result = flutter::MethodResult<Value>;
constexpr UINT kWakeMessage = WM_APP + 17;
constexpr UINT_PTR kAnimationTimer = 1;

bool Integer(const Value &value, int32_t &result) {
  if (const auto *number = std::get_if<int32_t>(&value)) {
    result = *number;
    return true;
  }
  if (const auto *number = std::get_if<int64_t>(&value)) {
    if (*number < INT32_MIN || *number > INT32_MAX)
      return false;
    result = static_cast<int32_t>(*number);
    return true;
  }
  return false;
}

struct Frame {
  std::shared_ptr<RustBridge> bridge;
  void *handle = nullptr;
  const uint8_t *pixels = nullptr;
  size_t width = 0;
  size_t height = 0;
  ~Frame() {
    if (handle)
      bridge->frame_free(handle);
  }
};

struct TextureState {
  std::mutex mutex;
  std::shared_ptr<Frame> frame;
  const bool trace_startup = [] {
    wchar_t value[2] = {};
    return GetEnvironmentVariableW(L"FLUTTER_SERVO_TRACE_STARTUP", value, 2) == 1 &&
           value[0] == L'1';
  }();
  bool traced_publish = false;
  bool traced_acquire = false;

  const FlutterDesktopPixelBuffer *Acquire() {
    struct Lease {
      std::shared_ptr<Frame> frame;
      FlutterDesktopPixelBuffer buffer;
    };
    std::lock_guard<std::mutex> lock(mutex);
    if (!frame)
      return nullptr;
    auto *lease = new Lease{frame, {}};
    lease->buffer.buffer = frame->pixels;
    lease->buffer.width = frame->width;
    lease->buffer.height = frame->height;
    lease->buffer.release_callback = [](void *context) {
      delete static_cast<Lease *>(context);
    };
    lease->buffer.release_context = lease;
    if (trace_startup && !traced_acquire) {
      traced_acquire = true;
      std::fputs("servo-startup texture_acquired upload\n", stderr);
    }
    return &lease->buffer;
  }
};

// Each publication owns an imported D3D resource, not just a borrowed handle.
struct SharedTextureState {
  struct Frame {
    FlutterDesktopGpuSurfaceDescriptor descriptor{};
    Microsoft::WRL::ComPtr<ID3D11Texture2D> resource;
  };
  flutter_servo::FrameMailbox<Frame> frames;
  // Raster-thread-only lease. The engine reads descriptor fields even after
  // invoking release_callback, so keep both metadata and resource until the
  // next acquisition (or texture unregistration).
  std::shared_ptr<const Frame> acquired;
  Microsoft::WRL::ComPtr<ID3D11Device> device;

  static std::shared_ptr<SharedTextureState> Create(
      flutter::PluginRegistrarWindows *registrar) {
    Microsoft::WRL::ComPtr<IDXGIAdapter> adapter;
    if (!registrar->GetGraphicsAdapter(adapter.GetAddressOf()))
      return nullptr;
    auto state = std::make_shared<SharedTextureState>();
    if (FAILED(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN,
                                nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                                state->device.GetAddressOf(), nullptr, nullptr)))
      return nullptr;
    return state;
  }

  bool Publish(size_t handle, uint32_t width, uint32_t height) {
    if (!handle || !flutter_servo::ValidSize(width, height))
      return false;
    const auto previous = frames.Acquire();
    if (previous && previous->descriptor.handle == reinterpret_cast<void *>(handle) &&
        previous->descriptor.width == width && previous->descriptor.height == height)
      return true;
    auto frame = std::make_shared<Frame>();
    if (FAILED(device->OpenSharedResource(
            reinterpret_cast<HANDLE>(handle),
            __uuidof(ID3D11Texture2D),
            reinterpret_cast<void **>(frame->resource.GetAddressOf()))))
      return false;
    D3D11_TEXTURE2D_DESC description{};
    frame->resource->GetDesc(&description);
    if (description.Width != width || description.Height != height ||
        description.Format != DXGI_FORMAT_B8G8R8A8_UNORM)
      return false;
    auto &descriptor = frame->descriptor;
    descriptor.struct_size = sizeof(descriptor);
    descriptor.handle = reinterpret_cast<void *>(handle);
    descriptor.width = descriptor.visible_width = width;
    descriptor.height = descriptor.visible_height = height;
    descriptor.format = kFlutterDesktopPixelFormatBGRA8888;
    frames.Publish(std::move(frame));
    return true;
  }

  void Clear() { frames.Publish(nullptr); }

  const bool trace_startup = [] {
    wchar_t value[2] = {};
    return GetEnvironmentVariableW(L"FLUTTER_SERVO_TRACE_STARTUP", value, 2) == 1 &&
           value[0] == L'1';
  }();
  bool traced_acquire = false;

  const FlutterDesktopGpuSurfaceDescriptor *Obtain() {
    acquired = frames.Acquire();
    if (!acquired)
      return nullptr;
    if (trace_startup && !traced_acquire) {
      traced_acquire = true;
      std::fputs("servo-startup texture_acquired shared\n", stderr);
    }
    return &acquired->descriptor;
  }
};

struct WakeTarget {
  HWND window = nullptr;
  std::atomic<bool> queued{false};
  static void Notify(void *context) {
    auto *target = static_cast<WakeTarget *>(context);
    if (!target->queued.exchange(true) &&
        !PostMessageW(target->window, kWakeMessage, 0, 0)) {
      target->queued.store(false);
    }
  }
};
} // namespace

class FlutterServoPlugin : public flutter::Plugin {
public:
  explicit FlutterServoPlugin(flutter::PluginRegistrarWindows *registrar)
      : registrar_(registrar),
        channel_(std::make_unique<flutter::MethodChannel<Value>>(
            registrar->messenger(), "flutter_servo",
            &flutter::StandardMethodCodec::GetInstance())) {
    channel_->SetMethodCallHandler([this](const auto &call, auto result) {
      Handle(call, std::move(result));
    });
    close_delegate_ = registrar_->RegisterTopLevelWindowProcDelegate(
        [this](HWND, UINT message, WPARAM, LPARAM) -> std::optional<LRESULT> {
          if (message == WM_DESTROY)
            Shutdown();
          return std::nullopt;
        });
  }

  ~FlutterServoPlugin() override {
    channel_->SetMethodCallHandler(nullptr);
    registrar_->UnregisterTopLevelWindowProcDelegate(close_delegate_);
    Shutdown();
    if (texture_id_ >= 0) {
      // The registrar may still be invoking the texture callback on its raster
      // thread. Keep the callback and its state until unregistration completes.
      registrar_->texture_registrar()->UnregisterTexture(
          texture_id_, [texture = texture_]() { (void)texture; });
    }
  }

private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam) {
    auto *self = reinterpret_cast<FlutterServoPlugin *>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<FlutterServoPlugin *>(
          reinterpret_cast<CREATESTRUCTW *>(lparam)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(self));
    }
    if (self && message == kWakeMessage) {
      self->wake_.queued.store(false);
      // While animating, coalesce wakeups into the next scheduled frame.
      if (!self->animation_timer_)
        self->Pump(false);
      return 0;
    }
    if (self && message == WM_TIMER && wparam == kAnimationTimer) {
      self->Pump(false);
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  bool EnsureSession(std::string &error) {
    if (session_)
      return true;
    if (closing_) {
      error = "The browser is shutting down.";
      return false;
    }
    if (state_->trace_startup)
      std::fputs("servo-startup bridge_load_start\n", stderr);
    if (!bridge_->Load(error))
      return false;
    if (state_->trace_startup)
      std::fputs("servo-startup bridge_load_done\n", stderr);
    if (!wake_.window) {
      WNDCLASSW window_class{};
      window_class.lpfnWndProc = WindowProc;
      window_class.hInstance = GetModuleHandleW(nullptr);
      window_class.lpszClassName = L"FlutterServoWakeWindow";
      if (!RegisterClassW(&window_class) &&
          GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        error = "Cannot register the Servo message window.";
        return false;
      }
      wake_.window =
          CreateWindowExW(0, window_class.lpszClassName, L"", 0, 0, 0, 0, 0,
                          HWND_MESSAGE, nullptr, window_class.hInstance, this);
      if (!wake_.window) {
        error = "Cannot create the Servo message window.";
        return false;
      }
    }
    const auto http = http_proxy_ ? http_proxy_->c_str() : nullptr;
    const auto https = https_proxy_ ? https_proxy_->c_str() : nullptr;
    const auto bypass = no_proxy_ ? no_proxy_->c_str() : nullptr;
    if (user_agent_ && !bridge_->session_new_with_user_agent) {
      error = "User-agent override requires a newer Servo library.";
      return false;
    }
    session_ = user_agent_ ? bridge_->session_new_with_user_agent(http, https, bypass, user_agent_->c_str())
                           : bridge_->session_new(http, https, bypass);
    if (!session_) {
      error = "Servo initialization failed. See the native console output.";
      return false;
    }
    bridge_->set_wake_callback(session_, WakeTarget::Notify, &wake_);
    ApplyViewportScale();
    return true;
  }

  void ApplyViewportScale() {
    if (bridge_->set_viewport_scale)
      bridge_->set_viewport_scale(session_, display_scale_, page_zoom_);
  }

  void Shutdown() {
    closing_ = true;
    // Invalidate the shared handle so the raster-thread descriptor callback
    // stops handing the engine a handle whose backing surface is about to be
    // destroyed by session_free() below.
    if (shared_state_)
      shared_state_->Clear();
    if (session_)
      bridge_->set_wake_callback(session_, nullptr, nullptr);
    if (wake_.window) {
      KillTimer(wake_.window, kAnimationTimer);
      DestroyWindow(wake_.window);
      wake_.window = nullptr;
    }
    animation_timer_ = false;
    if (session_) {
      bridge_->session_free(session_);
      session_ = nullptr;
    }
  }

  void Notify(const char *method, Value value = Value()) {
    channel_->InvokeMethod(method, std::make_unique<Value>(std::move(value)));
  }

  void SetProgress(int progress) {
    if (progress != progress_) {
      progress_ = progress;
      Notify("loadStateChanged", Value(progress));
    }
  }

  bool RegisterCpuTexture() {
    auto next = std::make_shared<flutter::TextureVariant>(
        flutter::PixelBufferTexture(
            [state = state_](size_t, size_t) { return state->Acquire(); }));
    auto *textures = registrar_->texture_registrar();
    const auto id = textures->RegisterTexture(next.get());
    if (id < 0)
      return false;
    if (texture_id_ >= 0) {
      shared_state_->Clear();
      textures->UnregisterTexture(texture_id_,
                                  [old = texture_]() { (void)old; });
      Notify("textureReplaced", Value(List{Value(texture_id_), Value(id)}));
    }
    shared_state_.reset();
    texture_ = std::move(next);
    texture_id_ = id;
    return true;
  }

  bool PublishFrame() {
    const auto path = flutter_servo::SelectFrame(
        shared_state_ != nullptr,
        [&] { return bridge_->session_render_shared(session_, width_, height_); },
        [&] {
          size_t handle = 0;
          uint32_t w = 0, h = 0;
          return bridge_->session_shared_texture_info(session_, &handle, &w, &h) &&
                 shared_state_->Publish(handle, w, h);
        });
    if (path == flutter_servo::FramePath::Waiting)
      return false;
    if (path == flutter_servo::FramePath::Shared)
      return true;
    if (shared_state_ && !RegisterCpuTexture())
      return false;
    auto frame = std::make_shared<Frame>();
    frame->bridge = bridge_;
    frame->width = width_;
    frame->height = height_;
    size_t length = 0;
    frame->handle = bridge_->render_frame(session_, width_, height_,
                                          &frame->pixels, &length);
    if (!frame->handle || !frame->pixels ||
        length != static_cast<size_t>(width_) * height_ * 4)
      return false;
    std::lock_guard<std::mutex> lock(state_->mutex);
    state_->frame = std::move(frame);
    return true;
  }

  void Pump(bool force) {
    if (!session_ || closing_ || texture_id_ < 0)
      return;
    if ((bridge_->poll(session_) || force) && PublishFrame()) {
      if (state_->trace_startup && !state_->traced_publish) {
        state_->traced_publish = true;
        std::fputs(shared_state_ ? "servo-startup texture_published shared\n"
                                 : "servo-startup texture_published\n", stderr);
      }
      registrar_->texture_registrar()->MarkTextureFrameAvailable(texture_id_);
      if (!has_frame_) {
        has_frame_ = true;
        Notify("frameAvailable");
      }
    }
    SetProgress(bridge_->load_progress(session_));
    char url[16384]{};
    bool back = false, forward = false;
    if (bridge_->navigation_state(session_, url, sizeof(url), &back,
                                  &forward)) {
      List navigation{Value(url), Value(back), Value(forward)};
      if (navigation != navigation_) {
        navigation_ = navigation;
        Notify("navigationStateChanged", Value(navigation));
      }
    }
    for (int i = 0; i < 64; ++i) {
      char *event = bridge_->take_control_event(session_);
      if (!event)
        break;
      const std::string copy(event);
      bridge_->control_event_free(event);
      Notify("embedderControl", Value(copy));
      if (i == 63)
        WakeTarget::Notify(&wake_);
    }
    const bool animate = progress_ != 3 && bridge_->is_animating(session_);
    if (animate && !animation_timer_) {
      animation_timer_ =
          SetTimer(wake_.window, kAnimationTimer, 16, nullptr) != 0;
    } else if (!animate && animation_timer_) {
      KillTimer(wake_.window, kAnimationTimer);
      animation_timer_ = false;
    }
  }

  void Handle(const flutter::MethodCall<Value> &call,
              std::unique_ptr<Result> result) {
    const auto &method = call.method_name();
    const auto *args = call.arguments();
    const auto *list = args ? std::get_if<List>(args) : nullptr;
    auto invalid = [&] {
      result->Error("invalid-args", "Invalid arguments for " + method);
    };
    if (closing_) {
      result->Error("session-closed", "The browser is shutting down.");
      return;
    }

    if (method == "createTexture" || method == "resizeTexture") {
      int32_t width = 0, height = 0;
      if (!list || (list->size() != 2 && list->size() != 4) || !Integer((*list)[0], width) ||
          !Integer((*list)[1], height) || !flutter_servo::ValidSize(width, height)) {
        invalid();
        return;
      }
      if (method == "resizeTexture" && texture_id_ < 0) {
        result->Error("texture-missing",
                      "Create the texture before resizing it.");
        return;
      }
      if (list->size() == 4) {
        const auto *scale = std::get_if<double>(&(*list)[2]);
        const auto *zoom = std::get_if<double>(&(*list)[3]);
        if (!scale || !zoom || !flutter_servo::ValidScale(*scale, *zoom)) {
          invalid();
          return;
        }
        display_scale_ = static_cast<float>(*scale);
        page_zoom_ = static_cast<float>(*zoom);
      }
      width_ = static_cast<uint32_t>(width);
      height_ = static_cast<uint32_t>(height);
      if (texture_id_ < 0) {
        wchar_t value[2] = {};
        const bool requested = GetEnvironmentVariableW(
            L"FLUTTER_SERVO_DXGI", value, 2) == 1 && value[0] == L'1';
        std::string error;
        if (requested && !EnsureSession(error)) {
          result->Error("session-create-failed", error);
          return;
        }
        if (requested && bridge_->session_shared_texture_supported &&
            bridge_->session_shared_texture_supported(session_) &&
            bridge_->session_render_shared && bridge_->session_shared_texture_info) {
          shared_state_ = SharedTextureState::Create(registrar_);
        }
        if (shared_state_) {
          texture_ = std::make_shared<flutter::TextureVariant>(
              flutter::GpuSurfaceTexture(
                  kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
                  [state = shared_state_](size_t, size_t) {
                    return state->Obtain();
                  }));
          texture_id_ =
              registrar_->texture_registrar()->RegisterTexture(texture_.get());
        }
        if (texture_id_ < 0 && !RegisterCpuTexture()) {
          result->Error("texture-register-failed",
                        "Cannot register the Servo texture.");
          return;
        }
      } else if (session_) {
        // resizeTexture: re-render at the new size.
        ApplyViewportScale();
        Pump(true);
      }
      if (has_frame_)
        Notify("frameAvailable");
      result->Success(Value(texture_id_));
      return;
    }
    if (method == "setUserAgent") {
      const auto *text = args ? std::get_if<std::string>(args) : nullptr;
      if (!text) {
        invalid();
        return;
      }
      if (session_) {
        result->Error("session-locked", "Set the user agent before loading the first page.");
        return;
      }
      user_agent_ = *text;
      result->Success();
      return;
    }
    if (method == "setProxySettings") {
      if (!list || list->size() != 3) {
        invalid();
        return;
      }
      for (const auto &item : *list) {
        if (!std::holds_alternative<std::monostate>(item) &&
            !std::get_if<std::string>(&item)) {
          invalid();
          return;
        }
      }
      if (session_) {
        result->Error("session-locked",
                      "Set proxies before loading the first page.");
        return;
      }
      auto proxy = [](const Value &value) -> std::optional<std::string> {
        if (const auto *text = std::get_if<std::string>(&value))
          return *text;
        return std::nullopt;
      };
      http_proxy_ = proxy((*list)[0]);
      https_proxy_ = proxy((*list)[1]);
      no_proxy_ = proxy((*list)[2]);
      result->Success();
      return;
    }
    if (method == "setUrl" || method == "setPolicyUrl" || method == "setHtml") {
      const auto *text = list && list->size() == 1
                             ? std::get_if<std::string>(&(*list)[0])
                             : nullptr;
      if (!text) {
        invalid();
        return;
      }
      if (texture_id_ < 0) {
        result->Error("texture-missing",
                      "Create the texture before loading content.");
        return;
      }
      std::string error;
      if (!EnsureSession(error)) {
        result->Error("session-create-failed", error);
        return;
      }
      if (method == "setPolicyUrl" && (!bridge_->control_response ||
          !bridge_->control_response(session_, R"({"type":"requireNavigationPolicy"})"))) {
        result->Error("unsupported-navigation-policy", "Native policy unavailable.");
        return;
      }
      const bool accepted = method != "setHtml"
                                ? bridge_->set_url(session_, text->c_str())
                                : bridge_->set_html(session_, text->c_str());
      if (!accepted) {
        result->Error("session-update-failed", "Servo rejected the content.");
        return;
      }
      SetProgress(0);
      Pump(true);
      result->Success();
      return;
    }
    if (method == "selectTab") {
      if (!list || list->size() != 2) {
        invalid();
        return;
      }
      const auto *id32 = std::get_if<int32_t>(&(*list)[0]);
      const auto *id64 = std::get_if<int64_t>(&(*list)[0]);
      const int64_t id = id32 ? *id32 : (id64 ? *id64 : -1);
      const auto *close_previous = std::get_if<bool>(&(*list)[1]);
      if (id < 0 || !close_previous) {
        invalid();
        return;
      }
      const bool accepted = session_ && bridge_->select_tab &&
          bridge_->select_tab(session_, static_cast<uint64_t>(id), *close_previous);
      if (accepted) {
        navigation_.clear();
        progress_ = -1;
        has_frame_ = false;
        Pump(true);
      }
      result->Success(Value(accepted));
      return;
    }
    if (method == "refreshTexture" || method == "goBack" ||
        method == "goForward" || method == "reload") {
      if (!session_) {
        result->Error("session-missing", "Load content first.");
        return;
      }
      if (method == "refreshTexture") {
        Pump(true);
        result->Success(Value(bridge_->is_animating(session_)));
        return;
      }
      bool accepted = method == "goBack"      ? bridge_->go_back(session_)
                      : method == "goForward" ? bridge_->go_forward(session_)
                                              : bridge_->reload(session_);
      if (accepted)
        SetProgress(0);
      Pump(true);
      result->Success(Value(accepted));
      return;
    }
    if (method == "respondToControl") {
      const auto *response = args ? std::get_if<std::string>(args) : nullptr;
      if (!response) {
        invalid();
        return;
      }
      bool accepted =
          session_ && bridge_->control_response(session_, response->c_str());
      if (accepted)
        WakeTarget::Notify(&wake_);
      result->Success(Value(accepted));
      return;
    }
    const bool input =
        method == "notifyMouseMove" || method == "notifyMouseButton" ||
        method == "notifyMouseLeaveViewport" || method == "notifyMouseWheel" ||
        method == "notifyKeyEvent" || method == "focusWebView" ||
        method == "blurWebView";
    if (!input) {
      result->NotImplemented();
      return;
    }
    if (!session_) {
      result->Error("session-missing", "Load content before sending input.");
      return;
    }
    bool accepted = false;
    if (method == "focusWebView")
      accepted = bridge_->focus(session_);
    else if (method == "blurWebView")
      accepted = bridge_->blur(session_);
    else if (method == "notifyMouseLeaveViewport")
      accepted = bridge_->mouse_leave(session_);
    else if (method == "notifyKeyEvent") {
      if (!list || list->size() != 3) {
        invalid();
        return;
      }
      const auto *label = std::get_if<std::string>(&(*list)[0]);
      const auto *character = std::get_if<std::string>(&(*list)[1]);
      const auto *down = std::get_if<bool>(&(*list)[2]);
      if (!label || !character || !down) {
        invalid();
        return;
      }
      accepted = bridge_->key_event(session_, label->c_str(),
                                    character->c_str(), *down);
    } else {
      int32_t x = 0, y = 0, a = 0, b = 0;
      const size_t count = method == "notifyMouseMove" ? 2 : 4;
      if (!list || list->size() != count || !Integer((*list)[0], x) ||
          !Integer((*list)[1], y)) {
        invalid();
        return;
      }
      if (method == "notifyMouseMove")
        accepted = bridge_->mouse_move(session_, x, y);
      else if (method == "notifyMouseWheel") {
        if (!Integer((*list)[2], a) || !Integer((*list)[3], b)) {
          invalid();
          return;
        }
        accepted = bridge_->mouse_wheel(session_, x, y, a, b);
      } else {
        const auto *down = std::get_if<bool>(&(*list)[3]);
        if (!Integer((*list)[2], a) || a < 0 || a > 4 || !down) {
          invalid();
          return;
        }
        accepted = bridge_->mouse_button(session_, x, y,
                                         static_cast<uint8_t>(a), *down);
      }
    }
    if (!accepted) {
      result->Error("input-failed", "Servo rejected the input event.");
      return;
    }
    WakeTarget::Notify(&wake_);
    result->Success();
  }

  flutter::PluginRegistrarWindows *registrar_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  std::shared_ptr<RustBridge> bridge_ = std::make_shared<RustBridge>();
  std::shared_ptr<TextureState> state_ = std::make_shared<TextureState>();
  std::shared_ptr<SharedTextureState> shared_state_;
  std::shared_ptr<flutter::TextureVariant> texture_;
  void *session_ = nullptr;
  WakeTarget wake_;
  int64_t texture_id_ = -1;
  uint32_t width_ = 1, height_ = 1;
  float display_scale_ = 1.0f, page_zoom_ = 1.0f;
  int progress_ = -1;
  int close_delegate_ = 0;
  bool has_frame_ = false, closing_ = false, animation_timer_ = false;
  List navigation_;
  std::optional<std::string> http_proxy_, https_proxy_, no_proxy_;
  std::optional<std::string> user_agent_;
};
} // namespace flutter_servo

void FlutterServoPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto *windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows_registrar->AddPlugin(
      std::make_unique<flutter_servo::FlutterServoPlugin>(windows_registrar));
}
