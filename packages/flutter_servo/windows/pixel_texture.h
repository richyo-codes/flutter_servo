#pragma once

#include "../native/servo_api.h"
#include "../native/frame_mailbox.h"
#include <flutter_texture_registrar.h>
#include <atomic>
#include <cstdio>

namespace flutter_servo {

struct PixelFrame {
  PixelFrame() = default;
  PixelFrame(const PixelFrame&) = delete;
  PixelFrame& operator=(const PixelFrame&) = delete;
  std::shared_ptr<ServoApi> bridge;
  void *handle = nullptr;
  const uint8_t *pixels = nullptr;
  size_t width = 0;
  size_t height = 0;
  ~PixelFrame() {
    if (handle)
      bridge->frame_free(handle);
  }
};

struct PixelTextureState {
  FrameMailbox<PixelFrame> frames;
  explicit PixelTextureState(bool trace) : trace_startup(trace) {}
  const bool trace_startup;
  bool traced_publish = false;
  std::atomic<bool> traced_acquire{false};

  const FlutterDesktopPixelBuffer *Acquire() {
    struct Lease {
      std::shared_ptr<const PixelFrame> frame;
      FlutterDesktopPixelBuffer buffer;
    };
    auto frame = frames.Acquire();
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
    if (trace_startup && !traced_acquire.exchange(true)) {
      std::fputs("servo-startup texture_acquired upload\n", stderr);
    }
    return &lease->buffer;
  }
};

}  // namespace flutter_servo
