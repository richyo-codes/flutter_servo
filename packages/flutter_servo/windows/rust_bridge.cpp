#include "rust_bridge.h"

#include <cstring>
#include <filesystem>
#include <vector>

namespace flutter_servo {
bool RustBridge::Load(std::string &error) {
  if (module_)
    return true;
  std::vector<wchar_t> path(32768);
  // Prefer the DLL already loaded by Dart Native Assets. Otherwise use the
  // application directory, never the working directory or an arbitrary PATH
  // DLL.
  const auto existing = GetModuleHandleW(L"rust_lib_flutter_servo.dll");
  const DWORD length = GetModuleFileNameW(existing, path.data(),
                                          static_cast<DWORD>(path.size()));
  if (!length || length >= path.size()) {
    error = "Cannot locate the application or Rust DLL.";
    return false;
  }
  auto library = std::filesystem::path(path.data());
  if (!existing)
    library = library.parent_path() / L"rust_lib_flutter_servo.dll";
  auto module = LoadLibraryExW(library.c_str(), nullptr,
                               LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                                   LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  if (!module) {
    error = "Cannot load rust_lib_flutter_servo.dll or one of its dependencies "
            "(Windows error " +
            std::to_string(GetLastError()) +
            "). Check the Native Assets build and DLL bundle.";
    return false;
  }

  if (const char* missing = LoadSymbols(
          [module](const char* name) { return GetProcAddress(module, name); })) {
    error = std::string("Rust DLL is missing ") + missing;
    FreeLibrary(module);
    return false;
  }
  // Keep one process-lifetime reference: Flutter's raster thread can release
  // Rust-owned frames after plugin teardown, and Servo has global worker state.
  module_ = module;
  return true;
}
} // namespace flutter_servo
