#pragma once

#include <memory>
#include <mutex>
#include <utility>

namespace flutter_servo {
// Publisher ownership and raster ownership are independent. Clearing or
// replacing the published frame must not invalidate an acquired frame.
template <typename Frame>
class FrameMailbox {
 public:
  void Publish(std::shared_ptr<const Frame> frame) {
    std::lock_guard<std::mutex> lock(mutex_);
    frame_ = std::move(frame);
  }

  std::shared_ptr<const Frame> Acquire() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return frame_;
  }

 private:
  mutable std::mutex mutex_;
  std::shared_ptr<const Frame> frame_;
};
}  // namespace flutter_servo
