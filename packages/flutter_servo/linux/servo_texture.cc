#include "servo_texture.h"
#include "shared_frame.h"

#include <algorithm>
#include <cstdint>

#include <epoxy/gl.h>
#include <gtk/gtk.h>

struct _ServoTexture {
  FlTextureGL parent_instance;

  uint32_t width;
  uint32_t height;
  uint8_t* front_buffer;
  uint8_t* back_buffer;
  uint32_t front_width;
  uint32_t front_height;
  bool upload_pending;
  GBytes* published_bytes;
  bool trace_first_frame;
  bool trace_frames;
  GMutex buffer_mutex;
  GLuint texture_id;
  GWeakRef texture_context;
  EGLContext texture_egl_context;
  uint32_t texture_width;
  uint32_t texture_height;
  EGLDisplay consumer_display;
  ServoSharedFrame* shared_frame;
  bool shared_enabled;
};

G_DEFINE_TYPE(ServoTexture, servo_texture, fl_texture_gl_get_type())

static guint transfer_failed_signal;

static gboolean notify_transfer_failed(gpointer data) {
  g_signal_emit(data, transfer_failed_signal, 0);
  return G_SOURCE_REMOVE;
}

namespace {

class ScopedUploadState {
 public:
  ScopedUploadState() {
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &texture_);
    glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &buffer_);
    for (int i = 0; i < 4; i++) glGetIntegerv(fields_[i], &values_[i]);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    for (int i = 1; i < 4; i++) glPixelStorei(fields_[i], 0);
  }
  ~ScopedUploadState() {
    for (int i = 0; i < 4; i++) glPixelStorei(fields_[i], values_[i]);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, buffer_);
    glBindTexture(GL_TEXTURE_2D, texture_);
  }
 private:
  const GLenum fields_[4] = {GL_UNPACK_ALIGNMENT, GL_UNPACK_ROW_LENGTH,
                            GL_UNPACK_SKIP_ROWS, GL_UNPACK_SKIP_PIXELS};
  GLint values_[4] = {}, texture_ = 0, buffer_ = 0;
};

class ScopedMutexLock {
 public:
  explicit ScopedMutexLock(GMutex* mutex) : mutex_(mutex) {
    g_mutex_lock(mutex_);
  }
  ~ScopedMutexLock() { g_mutex_unlock(mutex_); }

  ScopedMutexLock(const ScopedMutexLock&) = delete;
  ScopedMutexLock& operator=(const ScopedMutexLock&) = delete;

 private:
  GMutex* mutex_;
};


}  // namespace

static void retire_texture(ServoTexture* self, GdkGLContext* current) {
  g_autoptr(GObject) owner = static_cast<GObject*>(g_weak_ref_get(&self->texture_context));
  // Never bind a raster context on another thread. If it isn't current,
  // leave its resources to the GL share group's teardown.
  if (self->texture_id && current && owner == G_OBJECT(current) &&
      self->texture_egl_context == eglGetCurrentContext()) {
    glDeleteTextures(1, &self->texture_id);
  }
  g_weak_ref_set(&self->texture_context, nullptr);
  self->texture_egl_context = EGL_NO_CONTEXT;
  self->texture_id = 0;
  self->texture_width = 0;
  self->texture_height = 0;
}

static void servo_texture_dispose(GObject* object) {
  ServoTexture* self = SERVO_TEXTURE(object);
  {
    const ScopedMutexLock lock(&self->buffer_mutex);
    retire_texture(self, gdk_gl_context_get_current());
  }
  G_OBJECT_CLASS(servo_texture_parent_class)->dispose(object);
}

static void servo_texture_finalize(GObject* object) {
  ServoTexture* self = SERVO_TEXTURE(object);
  {
    const ScopedMutexLock lock(&self->buffer_mutex);
    servo_shared_frame_free(self->shared_frame);
    g_free(self->front_buffer);
    g_free(self->back_buffer);
    g_clear_pointer(&self->published_bytes, g_bytes_unref);
    self->front_buffer = nullptr;
    self->back_buffer = nullptr;
  }
  g_mutex_clear(&self->buffer_mutex);
  g_weak_ref_clear(&self->texture_context);

  G_OBJECT_CLASS(servo_texture_parent_class)->finalize(object);
}

static gboolean servo_texture_populate(FlTextureGL* texture,
                                       uint32_t* target,
                                       uint32_t* name,
                                       uint32_t* width,
                                       uint32_t* height,
                                       GError** error) {
  (void)error;
  ServoTexture* self = SERVO_TEXTURE(texture);
  const ScopedMutexLock lock(&self->buffer_mutex);
  self->consumer_display = eglGetCurrentDisplay();
  GdkGLContext* current = gdk_gl_context_get_current();
  if (self->texture_id) {
    g_autoptr(GObject) owner = static_cast<GObject*>(g_weak_ref_get(&self->texture_context));
    if (owner != reinterpret_cast<GObject*>(current) ||
        self->texture_egl_context != eglGetCurrentContext()) {
      retire_texture(self, current);
      self->upload_pending = true;
    }
  }
  if (!self->shared_frame && !self->published_bytes && !self->front_buffer) {
    return FALSE;
  }
  // Flutter may composite the same texture while only the browser chrome changes.
  if (!self->upload_pending && self->texture_id && !self->trace_first_frame) {
    *target = GL_TEXTURE_2D;
    *name = self->texture_id;
    *width = self->front_width;
    *height = self->front_height;
    return TRUE;
  }
  const uint8_t* pixels = self->front_buffer;
  if (self->published_bytes != nullptr) {
    gsize len = 0;
    pixels = static_cast<const uint8_t*>(
        g_bytes_get_data(self->published_bytes, &len));
    if (pixels == nullptr ||
        len != static_cast<gsize>(self->front_width) * self->front_height * 4) {
      return FALSE;
    }
  }

  const gint64 start = self->trace_frames ? g_get_monotonic_time() : 0;
  const ScopedUploadState upload_state;
  if (self->texture_id == 0) {
    glGenTextures(1, &self->texture_id);
    if (self->texture_id == 0) {
      return FALSE;
    }
    g_weak_ref_set(&self->texture_context, current);
    self->texture_egl_context = eglGetCurrentContext();
    glBindTexture(GL_TEXTURE_2D, self->texture_id);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  } else {
    glBindTexture(GL_TEXTURE_2D, self->texture_id);
  }

  if (self->texture_width != self->front_width ||
      self->texture_height != self->front_height) {
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, self->front_width, self->front_height, 0,
                 GL_RGBA, GL_UNSIGNED_BYTE, self->shared_frame ? nullptr : pixels);
    self->texture_width = self->front_width;
    self->texture_height = self->front_height;
  } else if (self->upload_pending && !self->shared_frame) {
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, self->front_width, self->front_height, GL_RGBA,
                    GL_UNSIGNED_BYTE, pixels);
  }
  if (self->shared_frame && self->upload_pending) {
    if (!servo_shared_frame_copy(self->shared_frame, self->texture_id)) {
      g_warning("flutter_servo: shared GPU frame import failed; disabling GPU transfer");
      self->shared_enabled = false;
      servo_shared_frame_free(self->shared_frame);
      self->shared_frame = nullptr;
      self->upload_pending = false;
      // Raster-thread failure must wake the producer even for an idle page.
      g_idle_add_full(G_PRIORITY_DEFAULT, notify_transfer_failed,
                      g_object_ref(self), g_object_unref);
      return FALSE;
    }
  }
  if (self->trace_frames && self->upload_pending) {
    const gint64 now = g_get_monotonic_time();
    g_printerr("servo-frame %s %" G_GINT64_FORMAT " %" G_GINT64_FORMAT "\n",
               self->shared_frame ? "shared" : "upload", now, now - start);
  }
  self->upload_pending = false;

  *target = GL_TEXTURE_2D;
  *name = self->texture_id;
  *width = self->front_width;
  *height = self->front_height;
  if (self->trace_first_frame) {
    self->trace_first_frame = false;
    g_printerr("servo-startup texture_acquired %s\n",
               self->shared_frame ? "shared" : "upload");
  }
  return TRUE;
}

void servo_texture_trace_first_frame(ServoTexture* self) {
  const ScopedMutexLock lock(&self->buffer_mutex);
  self->trace_first_frame = true;
}

static void servo_texture_class_init(ServoTextureClass* klass) {
  transfer_failed_signal = g_signal_new(
      "transfer-failed", G_TYPE_FROM_CLASS(klass), G_SIGNAL_RUN_LAST,
      0, nullptr, nullptr, nullptr, G_TYPE_NONE, 0);
  G_OBJECT_CLASS(klass)->dispose = servo_texture_dispose;
  G_OBJECT_CLASS(klass)->finalize = servo_texture_finalize;
  FL_TEXTURE_GL_CLASS(klass)->populate = servo_texture_populate;
}

static void servo_texture_init(ServoTexture* self) {
  self->width = 1;
  self->height = 1;
  self->front_buffer = nullptr;
  self->back_buffer = nullptr;
  self->published_bytes = nullptr;
  g_mutex_init(&self->buffer_mutex);
  g_weak_ref_init(&self->texture_context, nullptr);
  self->texture_id = 0;
  self->texture_width = 0;
  self->texture_height = 0;
  self->consumer_display = EGL_NO_DISPLAY;
  self->shared_frame = nullptr;
  self->shared_enabled = g_strcmp0(g_getenv("FLUTTER_SERVO_GPU_TEXTURES"), "1") == 0;
  self->trace_frames = g_strcmp0(g_getenv("FLUTTER_SERVO_TRACE_FRAMES"), "1") == 0;
}

bool servo_texture_wants_shared_frame(ServoTexture* self) {
  const ScopedMutexLock lock(&self->buffer_mutex);
  return self->shared_enabled && self->consumer_display != EGL_NO_DISPLAY;
}

bool servo_texture_publish_current_frame(ServoTexture* self) {
  const ScopedMutexLock lock(&self->buffer_mutex);
  const bool reuse = self->shared_frame &&
      self->shared_frame->display == self->consumer_display &&
      self->shared_frame->width == self->width &&
      self->shared_frame->height == self->height;
  auto* frame = reuse
      ? (servo_shared_frame_update(self->shared_frame) ? self->shared_frame : nullptr)
      : servo_shared_frame_capture(self->consumer_display, self->width, self->height);
  if (!frame) {
    self->shared_enabled = false;
    g_warning("flutter_servo: GPU export unavailable; using CPU frame transfer");
    return false;
  }
  if (!self->shared_frame) g_message("flutter_servo: using shared EGL/DMA-BUF frames");
  if (!reuse) servo_shared_frame_free(self->shared_frame);
  self->shared_frame = frame;
  // The initial transparent placeholder is no longer needed. CPU fallback
  // allocates its own storage only if a subsequent transfer fails.
  g_clear_pointer(&self->front_buffer, g_free);
  g_clear_pointer(&self->back_buffer, g_free);
  g_clear_pointer(&self->published_bytes, g_bytes_unref);
  self->front_width = self->width;
  self->front_height = self->height;
  self->upload_pending = true;
  return true;
}

void servo_texture_clear_shared_frame(ServoTexture* self) {
  const ScopedMutexLock lock(&self->buffer_mutex);
  servo_shared_frame_free(self->shared_frame);
  self->shared_frame = nullptr;
}

ServoTexture* servo_texture_new(uint32_t width,
                                uint32_t height,
                                const gchar* seed) {
  ServoTexture* self =
      SERVO_TEXTURE(g_object_new(servo_texture_get_type(), nullptr));
  self->width = std::max(width, 1u);
  self->height = std::max(height, 1u);
  servo_texture_paint_placeholder(self, seed);
  return self;
}

void servo_texture_resize(ServoTexture* self, uint32_t width, uint32_t height) {
  g_return_if_fail(SERVO_IS_TEXTURE(self));

  width = std::max(width, 1u);
  height = std::max(height, 1u);
  if (self->width == width && self->height == height) {
    return;
  }

  const ScopedMutexLock lock(&self->buffer_mutex);
  self->width = width;
  self->height = height;
}

uint32_t servo_texture_get_width(ServoTexture* self) {
  g_return_val_if_fail(SERVO_IS_TEXTURE(self), 0);
  return self->width;
}

uint32_t servo_texture_get_height(ServoTexture* self) {
  g_return_val_if_fail(SERVO_IS_TEXTURE(self), 0);
  return self->height;
}

uint8_t* servo_texture_get_buffer(ServoTexture* self) {
  g_return_val_if_fail(SERVO_IS_TEXTURE(self), nullptr);
  const ScopedMutexLock lock(&self->buffer_mutex);
  self->back_buffer = static_cast<uint8_t*>(
      g_realloc(self->back_buffer, servo_texture_get_buffer_size(self)));
  return self->back_buffer;
}

size_t servo_texture_get_buffer_size(ServoTexture* self) {
  g_return_val_if_fail(SERVO_IS_TEXTURE(self), 0);
  return static_cast<size_t>(self->width) * self->height * 4;
}

void servo_texture_publish_frame(ServoTexture* self) {
  g_return_if_fail(SERVO_IS_TEXTURE(self));

  const ScopedMutexLock lock(&self->buffer_mutex);
  servo_shared_frame_free(self->shared_frame);
  self->shared_frame = nullptr;
  g_clear_pointer(&self->published_bytes, g_bytes_unref);
  std::swap(self->front_buffer, self->back_buffer);
  self->front_width = self->width;
  self->front_height = self->height;
  self->upload_pending = true;
}

bool servo_texture_publish_bytes(ServoTexture* self,
                                 GBytes* frame,
                                 uint32_t width,
                                 uint32_t height) {
  g_return_val_if_fail(SERVO_IS_TEXTURE(self), false);
  if (frame == nullptr || width == 0 || height == 0) {
    return false;
  }
  gsize len = 0;
  if (g_bytes_get_data(frame, &len) == nullptr ||
      len != static_cast<gsize>(width) * height * 4) {
    return false;
  }

  const ScopedMutexLock lock(&self->buffer_mutex);
  servo_shared_frame_free(self->shared_frame);
  self->shared_frame = nullptr;
  g_clear_pointer(&self->published_bytes, g_bytes_unref);
  self->published_bytes = frame;
  self->front_width = width;
  self->front_height = height;
  self->upload_pending = true;
  return true;
}

void servo_texture_paint_placeholder(ServoTexture* self, const gchar* seed) {
  g_return_if_fail(SERVO_IS_TEXTURE(self));
  (void)seed;
  std::fill_n(servo_texture_get_buffer(self), servo_texture_get_buffer_size(self), 0);
  servo_texture_publish_frame(self);
}
