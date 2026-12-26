// Portable C ABI smoke test. No Flutter, window server or network required.
#include "../packages/flutter_servo/native/servo_api.h"
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#ifdef _WIN32
#include <filesystem>
#include <windows.h>
#else
#include <dlfcn.h>
#endif

using flutter_servo::ServoApi;

static bool Verify(const ServoApi& api, void* session, uint32_t w, uint32_t h,
                   uint8_t red, uint8_t blue) {
  using namespace std::chrono;
  const auto deadline = steady_clock::now() + seconds(10);
  do {
    api.poll(session);
    const uint8_t* pixels = nullptr;
    size_t length = 0;
    void* frame = api.render_frame(session, w, h, &pixels, &length);
    if (frame) {
      bool valid = pixels && length == size_t(w) * h * 4;
      const uint32_t points[][2] = {{10, 10}, {w - 11, 10}, {10, h - 11},
                                    {w - 11, h - 11}, {w / 2, h / 2}};
      for (const auto& point : points) {
        if (!valid) break;
        const auto* p = pixels + (size_t(point[1]) * w + point[0]) * 4;
        valid = std::abs(p[0] - red) <= 16 && p[1] <= 16 &&
                std::abs(p[2] - blue) <= 16 && p[3] == 255;
      }
      api.frame_free(frame);
      if (valid) return true;
    }
    std::this_thread::sleep_for(milliseconds(16));
  } while (steady_clock::now() < deadline);
  std::fprintf(stderr, "Timed out waiting for %ux%u RGB(%u,0,%u)\n", w, h,
               unsigned(red), unsigned(blue));
  return false;
}

#ifdef _WIN32
static HMODULE LoadBundledDll(const std::filesystem::path& path) {
  auto module = LoadLibraryExW(path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                                                     LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  if (!module) {
    const DWORD error = GetLastError();
    std::fprintf(stderr, "Failed to load %ls (Windows error %lu)\n",
                 path.filename().c_str(), error);
  }
  return module;
}

int wmain(int argc, wchar_t** argv) {
#else
int main(int argc, char** argv) {
#endif
  if (argc != 2) {
    std::fprintf(stderr, "Usage: desktop_session_probe ABSOLUTE_LIBRARY_PATH\n");
    return 2;
  }
  ServoApi api;
#ifdef _WIN32
  const std::filesystem::path library = std::filesystem::absolute(argv[1]);
  const auto bundle = library.parent_path();
  // Surfman loads EGL by name after the initial DLL search has ended.
  // Keep both ANGLE modules resident for the lifetime of this probe.
  if (!LoadBundledDll(bundle / L"libGLESv2.dll") ||
      !LoadBundledDll(bundle / L"libEGL.dll"))
    return 2;
  auto module = LoadBundledDll(library);
  if (!module) return 2;
  auto lookup = [module](const char* name) { return GetProcAddress(module, name); };
#else
  auto module = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!module) {
    std::fprintf(stderr, "%s\n", dlerror());
    return 2;
  }
  auto lookup = [module](const char* name) { return dlsym(module, name); };
#endif
  if (const char* missing = api.LoadSymbols(lookup)) {
    std::fprintf(stderr, "Missing export: %s\n", missing);
    return 2;
  }
  void* session = api.session_new(nullptr, nullptr, nullptr);
  if (!session) return 1;
  char url[512] = {};
  bool back = false, forward = false;
  bool ok = api.set_html(session, "<!doctype html><style>html{background:red}</style>"
                                   "<script>document.onclick=()=>document.documentElement"
                                   ".style.background='magenta'</script>") &&
            Verify(api, session, 640, 360, 255, 0) &&
            api.focus(session) && api.mouse_move(session, 100, 100) &&
            api.mouse_button(session, 100, 100, 0, true) &&
            api.mouse_button(session, 100, 100, 0, false) &&
            Verify(api, session, 640, 360, 255, 255) &&
            api.set_html(session, "<!doctype html><style>html{background:blue}</style>") &&
            Verify(api, session, 640, 360, 0, 255) &&
            Verify(api, session, 320, 180, 0, 255) &&
            api.navigation_state(session, url, sizeof(url), &back, &forward) &&
            api.mouse_move(session, 100, 100) &&
            api.key_event(session, "a", "a", true) &&
            api.key_event(session, "a", "a", false) &&
            api.set_viewport_scale && api.set_viewport_scale(session, 1, 1);
  api.session_free(session);
  std::puts(ok ? "PASS: desktop frames, navigation, resize, input and teardown"
               : "FAIL: desktop session");
  return ok ? 0 : 1;
}
