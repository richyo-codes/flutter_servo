#import "ServoTexture.h"

#include <cassert>
#include <cstdint>
#include <cstring>

static void CheckPixels(CVPixelBufferRef buffer, size_t width, size_t height,
                        const uint8_t* rgba) {
  assert(buffer);
  assert(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA);
  assert(CVPixelBufferGetWidth(buffer) == width);
  assert(CVPixelBufferGetHeight(buffer) == height);
  assert(CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly) ==
         kCVReturnSuccess);
  const auto* base = static_cast<const uint8_t*>(CVPixelBufferGetBaseAddress(buffer));
  for (size_t y = 0; y < height; ++y) {
    const auto* row = base + y * CVPixelBufferGetBytesPerRow(buffer);
    for (size_t x = 0; x < width; ++x) {
      const auto* p = rgba + (y * width + x) * 4;
      const uint8_t expected[] = {p[2], p[1], p[0], p[3]};
      assert(std::memcmp(row + x * 4, expected, 4) == 0);
    }
  }
  CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
}

int main() {
  @autoreleasepool {
    ServoTexture* texture = [[ServoTexture alloc] init];
    assert(![texture copyPixelBuffer]);
    // Odd width exercises row padding. Distinct rows catch vertical flips.
    const uint8_t rgba[] = {
        255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
        1, 2, 3, 4, 10, 20, 30, 40, 100, 120, 140, 160};
    assert([texture publishRGBA:rgba length:sizeof(rgba) width:3 height:2]);
    CVPixelBufferRef original = [texture copyPixelBuffer];
    assert(![texture publishRGBA:rgba length:4 width:3 height:2]);
    CVPixelBufferRef retained = [texture copyPixelBuffer];
    assert(retained == original);
    CVPixelBufferRelease(retained);
    assert([texture publishRGBA:rgba length:4 width:1 height:1]);
    CVPixelBufferRef resized = [texture copyPixelBuffer];
    texture = nil;
    CheckPixels(original, 3, 2, rgba);
    CheckPixels(resized, 1, 1, rgba);
    CVPixelBufferRelease(original);
    CVPixelBufferRelease(resized);
  }
  return 0;
}
