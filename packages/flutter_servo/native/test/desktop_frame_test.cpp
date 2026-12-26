#include "../desktop_frame.h"

#include <cassert>
#include <limits>

int main() {
  using namespace servo_desktop;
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
