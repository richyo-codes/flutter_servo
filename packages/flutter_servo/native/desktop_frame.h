#pragma once

#include <cstdint>

namespace servo_desktop {
inline bool ValidSize(int64_t width, int64_t height) {
  return width > 0 && width <= 16384 && height > 0 && height <= 16384 &&
         width * height <= 64 * 1024 * 1024;
}

inline bool ValidScale(double scale, double zoom) {
  return scale >= 0.5 && scale <= 8.0 && zoom >= 0.5 && zoom <= 3.0;
}

enum class FramePath { Waiting, Shared, Cpu };

// An unpainted document needs another wake, not an expensive CPU readback.
template <typename Paint, typename Publish>
FramePath SelectFrame(bool shared, Paint paint, Publish publish) {
  if (!shared) return FramePath::Cpu;
  if (!paint()) return FramePath::Waiting;
  return publish() ? FramePath::Shared : FramePath::Cpu;
}
}  // namespace servo_desktop
