#include "../desktop_frame.h"
#include "../frame_mailbox.h"
#include "../servo_api.h"

#include <cassert>
#include <limits>
#include <atomic>
#include <thread>

static void TestAbiContract() {
  flutter_servo::ServoApi api;
  // Only symbol presence is tested; the real session probe calls the exports.
  const char* excluded = "";
  const auto lookup = [&](const char* name) -> void (*)() {
    if (std::strcmp(name, excluded) == 0) return nullptr;
    return +[] {};
  };
  assert(!api.LoadSymbols(lookup));
  assert(api.session_render_shared);
  excluded = "flutter_servo_session_render_shared";
  assert(!api.LoadSymbols(lookup));
  assert(!api.session_render_shared);
  excluded = "flutter_servo_session_copy_shared_frame";
  assert(!api.LoadSymbols(lookup));
  assert(!api.session_copy_shared_frame && api.render_frame);
  excluded = "flutter_servo_session_render_frame";
  const char* missing = api.LoadSymbols(lookup);
  assert(missing && std::strcmp(missing, excluded) == 0);
  assert(!api.LoadSymbols(lookup, true));
  assert(!api.render_frame && api.render_rgba);
  excluded = "flutter_servo_session_render_rgba";
  missing = api.LoadSymbols(lookup, true);
  assert(missing && std::strcmp(missing, excluded) == 0);
  excluded = "flutter_servo_session_set_html";
  assert(api.LoadSymbols(lookup));
  assert(api.LoadSymbols(lookup, true));
}

struct OwnedFrame {
  int width;
  int height;
  std::shared_ptr<int> resource;
};

static void TestMailbox() {
  flutter_servo::FrameMailbox<OwnedFrame> mailbox;
  assert(!mailbox.Acquire());
  auto resource = std::make_shared<int>(42);
  std::weak_ptr<int> weak = resource;
  mailbox.Publish(std::make_shared<OwnedFrame>(OwnedFrame{100, 200, resource}));
  resource.reset();
  auto acquired = mailbox.Acquire();
  mailbox.Publish(std::make_shared<OwnedFrame>(
      OwnedFrame{300, 600, std::make_shared<int>(43)}));
  assert(acquired->width == 100 && acquired->height == 200);
  assert(!weak.expired());
  mailbox.Publish(nullptr);
  assert(!mailbox.Acquire());
  assert(*acquired->resource == 42);
  acquired.reset();
  assert(weak.expired());

  std::atomic<bool> done{false};
  std::thread publisher([&] {
    for (int i = 1; i <= 10000; ++i) {
      mailbox.Publish(std::make_shared<OwnedFrame>(
          OwnedFrame{i, i * 2, nullptr}));
      if (i % 10 == 0) mailbox.Publish(nullptr);
    }
    done.store(true);
  });
  do {
    const auto frame = mailbox.Acquire();
    if (frame) assert(frame->height == frame->width * 2);
  } while (!done.load());
  publisher.join();
}

static void TestReadersOutliveMailbox() {
  std::shared_ptr<const OwnedFrame> first, second;
  std::weak_ptr<int> resource;
  {
    flutter_servo::FrameMailbox<OwnedFrame> mailbox;
    mailbox.Publish(std::make_shared<OwnedFrame>(
        OwnedFrame{100, 200, std::make_shared<int>(42)}));
    first = mailbox.Acquire();
    second = mailbox.Acquire();
    assert(first && first == second);
    resource = first->resource;
  }
  // A raster callback may finish after the texture has been unregistered.
  second.reset();
  assert(!resource.expired());
  assert(*first->resource == 42);
  first.reset();
  assert(resource.expired());
}

int main() {
  TestAbiContract();
  TestMailbox();
  TestReadersOutliveMailbox();
  using namespace flutter_servo;
  assert(ValidSize(16384, 4096));
  assert(!ValidSize(16384, 4097));
  assert(!ValidSize(INT64_MAX, INT64_MAX));
  assert(!ValidSize(1, 0));
  assert(ValidScale(0.5, 3.0));
  assert(ValidScale(8.0, 0.5));
  assert(!ValidScale(std::numeric_limits<double>::quiet_NaN(), 1));
  assert(!ValidScale(1, 3.01));

  int paints = 0, exports = 0;
  bool ready = false, available = false;
  const auto paint = [&] { ++paints; return ready; };
  const auto publish = [&] { ++exports; return available; };
  assert(SelectFrame(false, paint, publish) == FramePath::Cpu);
  assert(paints == 0 && exports == 0);
  assert(SelectFrame(true, paint, publish) == FramePath::Waiting);
  assert(paints == 1 && exports == 0);
  ready = true;
  assert(SelectFrame(true, paint, publish) == FramePath::Cpu);
  available = true;
  assert(SelectFrame(true, paint, publish) == FramePath::Shared);
  assert(paints == 3 && exports == 2);
}
