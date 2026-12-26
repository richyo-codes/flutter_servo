#import "FlutterServoPlugin.h"
#import "ServoTexture.h"
#include "desktop_frame.h"
#include "servo_api.h"
#include <dlfcn.h>

namespace {
void Wake(void* context) {
  dispatch_source_merge_data((__bridge dispatch_source_t)context, 1);
}

FlutterError* Error(NSString* code, NSString* message) {
  return [FlutterError errorWithCode:code message:message details:nil];
}

bool IsNumber(id value) {
  return [value isKindOfClass:NSNumber.class] &&
         CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID();
}

bool IsBoolean(id value) {
  return [value isKindOfClass:NSNumber.class] && !IsNumber(value);
}

bool IsInteger(id value) {
  return IsNumber(value) && !CFNumberIsFloatType((__bridge CFNumberRef)value) &&
         [value longLongValue] >= INT32_MIN && [value longLongValue] <= INT32_MAX;
}

bool IsText(id value) {
  return [value isKindOfClass:NSString.class];
}
}  // namespace

@implementation FlutterServoPlugin {
  flutter_servo::ServoApi _api;
  void* _session;
  FlutterMethodChannel* _channel;
  __weak id<FlutterTextureRegistry> _registry;
  ServoTexture* _texture;
  int64_t _textureId;
  uint32_t _width, _height;
  float _scale, _zoom;
  NSString* _userAgent;
  NSString* _proxies[3];
  NSArray* _navigation;
  int _progress;
  BOOL _hasFrame, _animationPending;
  dispatch_source_t _wake;
}

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
  FlutterServoPlugin* plugin = [[self alloc] init];
  plugin->_registry = registrar.textures;
  plugin->_scale = plugin->_zoom = 1;
  plugin->_progress = -1;
  plugin->_channel = [FlutterMethodChannel methodChannelWithName:@"flutter_servo"
                                                 binaryMessenger:registrar.messenger];
  [registrar addMethodCallDelegate:plugin channel:plugin->_channel];
}

- (void)dealloc {
  if (_session) _api.set_wake_callback(_session, nullptr, nullptr);
  if (_wake) dispatch_source_cancel(_wake);
  if (_texture) [_registry unregisterTexture:_textureId];
  if (_session) _api.session_free(_session);
}

- (FlutterError*)startSession {
  if (_session) return nil;
  // Flutter embeds the native asset as a framework. Never search the CWD.
  NSString* directory = NSBundle.mainBundle.privateFrameworksPath;
  if (!directory) return Error(@"library-missing", @"No app Frameworks directory.");
  NSString* path = [directory stringByAppendingPathComponent:
      @"rust_lib_flutter_servo.framework/rust_lib_flutter_servo"];
  static void* module = nullptr;
  if (!module) module = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
  if (!module) return Error(@"library-missing", @"Cannot open the Servo native asset.");
  const char* missing = _api.LoadSymbols([](const char* name) { return dlsym(module, name); });
  if (missing) return Error(@"missing-symbol", [NSString stringWithUTF8String:missing]);
  if (_userAgent && !_api.session_new_with_user_agent)
    return Error(@"unsupported-user-agent", @"Servo library lacks user agent support.");
  const char* http = _proxies[0].UTF8String;
  const char* https = _proxies[1].UTF8String;
  const char* bypass = _proxies[2].UTF8String;
  _session = _userAgent ? _api.session_new_with_user_agent(http, https, bypass, _userAgent.UTF8String)
                        : _api.session_new(http, https, bypass);
  if (!_session) return Error(@"session-create-failed", @"Servo initialization failed.");
  _wake = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, dispatch_get_main_queue());
  __weak FlutterServoPlugin* weakSelf = self;
  dispatch_source_set_event_handler(_wake, ^{ [weakSelf pump:NO]; });
  dispatch_resume(_wake);
  if (!_api.set_wake_callback(_session, Wake, (__bridge void*)_wake)) {
    dispatch_source_cancel(_wake);
    _wake = nil;
    _api.session_free(_session);
    _session = nullptr;
    return Error(@"wake-failed", @"Servo wake registration failed.");
  }
  if (_api.set_viewport_scale) _api.set_viewport_scale(_session, _scale, _zoom);
  return nil;
}

- (void)pump:(BOOL)force {
  if (!_session || !_texture) return;
  if (_api.poll(_session) || force) {
    const uint8_t* pixels = nullptr;
    size_t length = 0;
    void* frame = _api.render_frame(_session, _width, _height, &pixels, &length);
    if (frame) {
      BOOL published = [_texture publishRGBA:pixels length:length width:_width height:_height];
      _api.frame_free(frame);
      if (published) {
        [_registry textureFrameAvailable:_textureId];
        if (!_hasFrame) {
          _hasFrame = YES;
          [_channel invokeMethod:@"frameAvailable" arguments:nil];
        }
      }
    }
  }
  int progress = _api.load_progress(_session);
  if (_progress != progress) {
    _progress = progress;
    [_channel invokeMethod:@"loadStateChanged" arguments:@(progress)];
  }
  char url[16384] = {};
  bool back = false, forward = false;
  if (_api.navigation_state(_session, url, sizeof(url), &back, &forward)) {
    NSString* address = [NSString stringWithUTF8String:url];
    if (address) {
      NSArray* state = @[address, @(back), @(forward)];
      if (![_navigation isEqual:state]) {
        _navigation = state;
        [_channel invokeMethod:@"navigationStateChanged" arguments:state];
      }
    }
  }
  for (int i = 0; i < 64; ++i) {
    char* event = _api.take_control_event(_session);
    if (!event) break;
    NSString* json = [NSString stringWithUTF8String:event];
    _api.control_event_free(event);
    if (json) [_channel invokeMethod:@"embedderControl" arguments:json];
    if (i == 63) dispatch_source_merge_data(_wake, 1);
  }
  if (!_animationPending && _api.is_animating(_session)) {
    _animationPending = YES;
    __weak FlutterServoPlugin* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
      FlutterServoPlugin* plugin = weakSelf;
      if (!plugin) return;
      plugin->_animationPending = NO;
      [plugin pump:NO];
    });
  }
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  NSString* method = call.method;
  id args = call.arguments;
  NSArray<NSNumber*>* a = [args isKindOfClass:NSArray.class] ? args : nil;
  auto invalid = ^{ result(Error(@"invalid-args", method)); };
  if ([method isEqual:@"setUserAgent"] || [method isEqual:@"setProxySettings"]) {
    if (_session) return result(Error(@"session-locked", @"Configure before loading."));
    if ([method isEqual:@"setUserAgent"]) {
      if (!IsText(args)) return invalid();
      _userAgent = [args copy];
    } else {
      if (a.count != 3) return invalid();
      for (id item in a) if (item != NSNull.null && !IsText(item)) return invalid();
      for (int i = 0; i < 3; ++i) _proxies[i] = IsText(a[i]) ? args[i] : nil;
    }
    return result(nil);
  }
  if ([method isEqual:@"createTexture"] || [method isEqual:@"resizeTexture"]) {
    if ((a.count != 2 && a.count != 4) || !IsInteger(a[0]) || !IsInteger(a[1]) ||
        !flutter_servo::ValidSize(a[0].intValue, a[1].intValue)) return invalid();
    if (!_texture && [method isEqual:@"resizeTexture"])
      return result(Error(@"texture-missing", @"Create the texture first."));
    if (a.count == 4) {
      if (!IsNumber(a[2]) || !IsNumber(a[3]) ||
          !flutter_servo::ValidScale(a[2].doubleValue, a[3].doubleValue)) return invalid();
      _scale = a[2].floatValue;
      _zoom = a[3].floatValue;
    }
    _width = a[0].unsignedIntValue;
    _height = a[1].unsignedIntValue;
    if (!_texture) {
      _texture = [[ServoTexture alloc] init];
      _textureId = [_registry registerTexture:_texture];
      if (_textureId < 0) {
        _texture = nil;
        return result(Error(@"texture-register-failed", @"Cannot register Servo texture."));
      }
    }
    if (_session && _api.set_viewport_scale) _api.set_viewport_scale(_session, _scale, _zoom);
    if (_hasFrame) [_channel invokeMethod:@"frameAvailable" arguments:nil];
    [self pump:YES];
    return result(@(_textureId));
  }
  if ([method isEqual:@"setHtml"] || [method isEqual:@"setUrl"] || [method isEqual:@"setPolicyUrl"]) {
    if (a.count != 1 || !IsText(a[0])) return invalid();
    if (!_texture) return result(Error(@"texture-missing", @"Create the texture first."));
    FlutterError* error = [self startSession];
    if (error) return result(error);
    if ([method isEqual:@"setPolicyUrl"] &&
        !_api.control_response(_session, R"({"type":"requireNavigationPolicy"})"))
      return result(Error(@"unsupported-navigation-policy", @"Native policy unavailable."));
    auto load = [method isEqual:@"setHtml"] ? _api.set_html : _api.set_url;
    if (!load(_session, [args[0] UTF8String]))
      return result(Error(@"session-update-failed", @"Servo rejected content."));
    _progress = -1;
    [self pump:YES];
    return result(nil);
  }
  if ([method isEqual:@"respondToControl"]) {
    if (!IsText(args)) return invalid();
    bool accepted = _session && _api.control_response(_session, [args UTF8String]);
    if (accepted) dispatch_source_merge_data(_wake, 1);
    return result(@(accepted));
  }
  if ([method isEqual:@"selectTab"]) {
    if (a.count != 2 || !IsInteger(a[0]) || a[0].intValue < 0 || !IsBoolean(a[1])) return invalid();
    bool accepted = _session && _api.select_tab &&
        _api.select_tab(_session, a[0].unsignedLongLongValue, a[1].boolValue);
    if (accepted) {
      _progress = -1;
      _navigation = nil;
      _hasFrame = NO;
      [self pump:YES];
    }
    return result(@(accepted));
  }
  if (!_session) return result(Error(@"session-missing", @"Load content first."));
  if ([method isEqual:@"refreshTexture"]) {
    [self pump:YES];
    return result(@(_api.is_animating(_session)));
  }
  if ([method isEqual:@"goBack"] || [method isEqual:@"goForward"] || [method isEqual:@"reload"]) {
    auto command = [method isEqual:@"reload"] ? _api.reload :
                   [method isEqual:@"goBack"] ? _api.go_back : _api.go_forward;
    bool accepted = command(_session);
    [self pump:YES];
    return result(@(accepted));
  }
  bool accepted = false;
  if ([method isEqual:@"focusWebView"]) accepted = _api.focus(_session);
  else if ([method isEqual:@"blurWebView"]) accepted = _api.blur(_session);
  else if ([method isEqual:@"notifyMouseLeaveViewport"]) accepted = _api.mouse_leave(_session);
  else if ([method isEqual:@"notifyKeyEvent"]) {
    if (a.count != 3 || !IsText(a[0]) || !IsText(a[1]) || !IsBoolean(a[2])) return invalid();
    accepted = _api.key_event(_session, [args[0] UTF8String], [args[1] UTF8String], a[2].boolValue);
  } else if ([method isEqual:@"notifyMouseMove"] || [method isEqual:@"notifyMouseWheel"] ||
             [method isEqual:@"notifyMouseButton"]) {
    bool move = [method isEqual:@"notifyMouseMove"];
    if (a.count != (move ? 2 : 4) || !IsInteger(a[0]) || !IsInteger(a[1])) return invalid();
    int x = a[0].intValue, y = a[1].intValue;
    if (move) accepted = _api.mouse_move(_session, x, y);
    else if ([method isEqual:@"notifyMouseWheel"]) {
      if (!IsInteger(a[2]) || !IsInteger(a[3])) return invalid();
      accepted = _api.mouse_wheel(_session, x, y, a[2].intValue, a[3].intValue);
    } else {
      if (!IsInteger(a[2]) || a[2].intValue < 0 || a[2].intValue > 255 || !IsBoolean(a[3]))
        return invalid();
      accepted = _api.mouse_button(_session, x, y, a[2].unsignedCharValue, a[3].boolValue);
    }
  } else return result(FlutterMethodNotImplemented);
  if (accepted) dispatch_source_merge_data(_wake, 1);
  result(accepted ? nil : Error(@"input-failed", method));
}
@end
