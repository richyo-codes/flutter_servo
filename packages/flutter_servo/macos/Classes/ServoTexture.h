#import <FlutterMacOS/FlutterMacOS.h>
#import <CoreVideo/CoreVideo.h>

@interface ServoTexture : NSObject <FlutterTexture>
- (BOOL)publishRGBA:(const uint8_t*)pixels length:(size_t)length
              width:(uint32_t)width height:(uint32_t)height;
@end
