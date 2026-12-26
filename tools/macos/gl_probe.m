// Probes whether this machine provides Metal and/or OpenGL (CGL) at all,
// which decides whether Servo rendering is hardware-gated here or can fall
// back to Apple's software GL. See docs/macos.md.
//
// Build: clang -fobjc-arc -framework Cocoa -framework OpenGL -framework Metal \
//          -o gl_probe gl_probe.m
// Usage: ./gl_probe
#define GL_SILENCE_DEPRECATION
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl.h>

int main(int argc, char **argv) {
  @autoreleasepool {
    printf("== GL/Metal probe ==\n");

    // 1. Metal — nil on GPU-less VMs; Flutter's UI hard-requires a device.
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    printf("MTLCreateSystemDefaultDevice: %s\n",
           dev ? [[dev name] UTF8String] : "nil");

    // 2. Displays.
    CGDirectDisplayID displays[8];
    uint32_t n = 0;
    CGGetOnlineDisplayList(8, displays, &n);
    printf("online displays: %u\n", n);
    for (uint32_t i = 0; i < n; i++) {
      CGRect b = CGDisplayBounds(displays[i]);
      printf("  display %u: %ux%u @(%g,%g)\n", displays[i],
             (unsigned)b.size.width, (unsigned)b.size.height, b.origin.x,
             b.origin.y);
    }

    // 3. CGL generic (double-buffered) pixel format.
    CGLPixelFormatAttribute attrs[] = {kCGLPFADoubleBuffer,
                                       (CGLPixelFormatAttribute)0};
    CGLPixelFormatObj pf = NULL;
    GLint npix = 0;
    CGLError e1 = CGLChoosePixelFormat(attrs, &pf, &npix);
    printf("CGLChoosePixelFormat: err=%d npix=%d pf=%s\n", (int)e1, (int)npix,
           pf ? "set" : "null");
    if (e1 != kCGLNoError || !pf) {
      printf("RESULT: CGL unavailable (err=%d)\n", (int)e1);
      return 1;
    }

    // 4. Offscreen context + GL strings.
    CGLContextObj ctx = NULL;
    CGLError e2 = CGLCreateContext(pf, NULL, &ctx);
    printf("CGLCreateContext: err=%d ctx=%s\n", (int)e2, ctx ? "OK" : "NULL");
    if (e2 != kCGLNoError || !ctx) {
      printf("RESULT: context creation failed (err=%d)\n", (int)e2);
      return 2;
    }
    CGLError e3 = CGLSetCurrentContext(ctx);
    printf("CGLSetCurrentContext: err=%d\n", (int)e3);
    const unsigned char *s = glGetString(GL_VENDOR);
    const unsigned char *r = glGetString(GL_RENDERER);
    const unsigned char *v = glGetString(GL_VERSION);
    printf("GL_VENDOR:   %s\n", s ? (const char *)s : "(null)");
    printf("GL_RENDERER: %s\n", r ? (const char *)r : "(null)");
    printf("GL_VERSION:  %s\n", v ? (const char *)v : "(null)");
    printf("RESULT: GL context WORKS\n");
    return 0;
  }
}