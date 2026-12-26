#ifndef FLUTTER_SERVO_WINDOWS_RUST_BRIDGE_H_
#define FLUTTER_SERVO_WINDOWS_RUST_BRIDGE_H_

#include <windows.h>
#include "../native/servo_api.h"

#include <cstddef>
#include <cstdint>
#include <string>

namespace flutter_servo {

struct RustBridge : ServoApi {
  bool Load(std::string &error);

private:
  HMODULE module_ = nullptr;
};

} // namespace flutter_servo
#endif
