package ca.richyoung.flutter_servo;

import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;

// Normal builds have no Servo JNI dependency or preview channel.
final class AndroidServoPreview {
    void attach(FlutterPluginBinding binding) {}
    void detach() {}
}
