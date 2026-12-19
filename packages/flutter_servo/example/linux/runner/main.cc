#include "my_application.h"

#include <glib.h>

int main(int argc, char** argv) {
  // Decide before GTK and Flutter create contexts or start worker threads.
#if GTK_MAJOR_VERSION == 3
  const char* backend = g_getenv("GDK_BACKEND");
  const char* wayland = g_getenv("WAYLAND_DISPLAY");
  if ((!backend || g_str_equal(backend, "wayland")) && wayland && *wayland &&
      !g_getenv("LIBGL_ALWAYS_SOFTWARE")) {
    g_setenv("FLUTTER_SERVO_GPU_TEXTURES", "1", FALSE);
  }
#endif
  if (g_strcmp0(g_getenv("FLUTTER_SERVO_GPU_TEXTURES"), "1") != 0 &&
      !g_getenv("DRI_PRIME")) {
    g_setenv("LIBGL_ALWAYS_SOFTWARE", "1", FALSE);
  }

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
