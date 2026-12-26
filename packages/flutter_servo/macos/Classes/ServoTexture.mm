#import "ServoTexture.h"
#import <Accelerate/Accelerate.h>
#include "frame_mailbox.h"
#include "desktop_frame.h"
#include <type_traits>

using PixelBuffer = std::remove_pointer_t<CVPixelBufferRef>;

@implementation ServoTexture {
  flutter_servo::FrameMailbox<PixelBuffer> _frames;
}

- (BOOL)publishRGBA:(const uint8_t*)pixels length:(size_t)length
              width:(uint32_t)width height:(uint32_t)height {
  if (!pixels || !flutter_servo::ValidSize(width, height) ||
      length != size_t(width) * height * 4) return NO;
  CVPixelBufferRef buffer = nullptr;
  NSDictionary* options = @{(__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey: @{},
                            (__bridge NSString*)kCVPixelBufferMetalCompatibilityKey: @YES};
  if (CVPixelBufferCreate(nullptr, width, height, kCVPixelFormatType_32BGRA,
                          (__bridge CFDictionaryRef)options, &buffer) != kCVReturnSuccess)
    return NO;
  auto frame = std::shared_ptr<PixelBuffer>(buffer, [](CVPixelBufferRef b) { CVPixelBufferRelease(b); });
  if (CVPixelBufferLockBaseAddress(buffer, 0) != kCVReturnSuccess) return NO;
  vImage_Buffer src = {const_cast<uint8_t*>(pixels), height, width, size_t(width) * 4};
  vImage_Buffer dst = {CVPixelBufferGetBaseAddress(buffer), height, width,
                       CVPixelBufferGetBytesPerRow(buffer)};
  const uint8_t channels[] = {2, 1, 0, 3};
  const auto status = vImagePermuteChannels_ARGB8888(&src, &dst, channels, kvImageNoFlags);
  CVPixelBufferUnlockBaseAddress(buffer, 0);
  if (status != kvImageNoError) return NO;
  _frames.Publish(std::move(frame));
  return YES;
}

- (CVPixelBufferRef)copyPixelBuffer {
  auto frame = _frames.Acquire();
  return frame ? CVPixelBufferRetain(const_cast<CVPixelBufferRef>(frame.get())) : nullptr;
}
@end
