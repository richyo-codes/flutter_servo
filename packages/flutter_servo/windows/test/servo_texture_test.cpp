#include "../pixel_texture.h"

#include <cassert>

using flutter_servo::PixelFrame;
using flutter_servo::PixelTextureState;
using flutter_servo::ServoApi;

static std::shared_ptr<PixelFrame> MakeFrame(int* releases, size_t width) {
  auto frame = std::make_shared<PixelFrame>();
  frame->bridge = std::make_shared<ServoApi>();
  frame->bridge->frame_free = [](void* handle) { ++*static_cast<int*>(handle); };
  frame->handle = releases;
  static const uint8_t pixels[] = {1, 2, 3, 255, 4, 5, 6, 255};
  frame->pixels = pixels;
  frame->width = width;
  frame->height = 1;
  return frame;
}

int main() {
  int original = 0, resized = 0;
  auto state = std::make_unique<PixelTextureState>(false);
  assert(!state->Acquire());
  state->frames.Publish(MakeFrame(&original, 1));
  const auto* first = state->Acquire();
  const auto* second = state->Acquire();
  state->frames.Publish(MakeFrame(&resized, 2));
  const auto* last = state->Acquire();
  state.reset();
  assert(original == 0 && resized == 0);
  assert(first->width == 1 && first->height == 1 && first->buffer[0] == 1);
  assert(last->width == 2 && last->buffer[4] == 4);
  second->release_callback(second->release_context);
  assert(original == 0);
  last->release_callback(last->release_context);
  assert(resized == 1);
  first->release_callback(first->release_context);
  assert(original == 1);
}
