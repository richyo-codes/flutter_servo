#include "../servo_texture.h"

#include <epoxy/gl.h>
#include <gtk/gtk.h>

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_widget_realize(window);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GdkGLContext) context =
      gdk_window_create_gl_context(gtk_widget_get_window(window), &error);
  g_assert_no_error(error);
  g_assert_nonnull(context);
  g_assert_true(gdk_gl_context_realize(context, &error));
  g_assert_no_error(error);
  gdk_gl_context_make_current(context);
  g_assert_true(gdk_gl_context_get_current() == context);

  const uint8_t pixels[] = {
      255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
      1, 2, 3, 4, 10, 20, 30, 40, 100, 120, 140, 160};
  ServoTexture* texture = servo_texture_new(3, 2, "");
  g_assert_true(servo_texture_publish_bytes(
      texture, g_bytes_new_static(pixels, sizeof(pixels)), 3, 2));
  uint32_t target, name, width, height;
  auto* gl = FL_TEXTURE_GL(texture);
  g_assert_true(FL_TEXTURE_GL_GET_CLASS(gl)->populate(
      gl, &target, &name, &width, &height, &error));
  g_assert_no_error(error);
  g_assert_cmpuint(width, ==, 3);
  g_assert_cmpuint(height, ==, 2);
  g_assert_true(glIsTexture(name));

  GLuint fbo = 0;
  glGenFramebuffers(1, &fbo);
  glBindFramebuffer(GL_FRAMEBUFFER, fbo);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, target, name, 0);
  g_assert_cmpuint(glCheckFramebufferStatus(GL_FRAMEBUFFER), ==, GL_FRAMEBUFFER_COMPLETE);
  uint8_t actual[sizeof(pixels)] = {};
  glReadPixels(0, 0, 3, 2, GL_RGBA, GL_UNSIGNED_BYTE, actual);
  g_assert_cmpuint(glGetError(), ==, GL_NO_ERROR);
  g_assert_cmpmem(actual, sizeof(actual), pixels, sizeof(pixels));
  glDeleteFramebuffers(1, &fbo);
  g_object_unref(texture);
  g_assert_false(glIsTexture(name));
  gdk_gl_context_clear_current();
  gtk_widget_destroy(window);
  g_print("PASS: GTK3 GL upload, pixel order and owning-context deletion\n");
}
