package ca.richyoung.flutter_servo;

import android.content.Context;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.util.Size;
import android.view.Choreographer;
import android.view.Surface;
import io.flutter.embedding.engine.plugins.FlutterPlugin.FlutterPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry.SurfaceTextureEntry;
import org.servo.servoview.JNIServo;

final class AndroidServoPreview {
    private MethodChannel channel;
    private SurfaceTextureEntry entry;
    private static AndroidServoPreview owner;

    void attach(FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "flutter_servo/android_preview");
        channel.setMethodCallHandler((call, result) -> {
            if (call.method.equals("create")) {
                if (owner != null) {
                    result.error("busy", "Only one Servo preview can be mounted.", null);
                    return;
                }
                String url = call.argument("url");
                if (url == null || !url.startsWith("data:text/html;")) {
                    result.error("invalid-html", "Expected local HTML.", null);
                    return;
                }
                owner = this;
                entry = binding.getTextureRegistry().createSurfaceTexture();
                Size size = resize(call);
                Surface surface = new Surface(entry.surfaceTexture());
                Context context = binding.getApplicationContext();
                long id = entry.id();
                Engine.INSTANCE.open(context, surface, size, url, error -> {
                    if (entry == null || entry.id() != id) {
                        result.error("disposed", "Preview closed during startup.", null);
                    } else if (error != null) {
                        close();
                        result.error("servo-init", error, null);
                    } else {
                        result.success(id);
                    }
                });
                return;
            }
            Number id = call.argument("id");
            if (entry == null || id == null || entry.id() != id.longValue()) {
                result.success(null);
                return;
            }
            Engine engine = Engine.INSTANCE;
            switch (call.method) {
                case "resize":
                    Size size = resize(call);
                    engine.thread.post(() -> engine.jni.resize(size));
                    break;
                case "touch":
                    String phase = call.argument("phase");
                    int pointer = call.argument("pointer");
                    float x = call.<Number>argument("x").floatValue();
                    float y = call.<Number>argument("y").floatValue();
                    engine.thread.post(() -> {
                        switch (phase) {
                            case "down": engine.jni.touchDown(x, y, pointer); break;
                            case "move": engine.jni.touchMove(x, y, pointer); break;
                            case "up": engine.jni.touchUp(x, y, pointer); break;
                            case "cancel": engine.jni.touchCancel(x, y, pointer); break;
                        }
                    });
                    break;
                case "dispose": close(); break;
                default: result.notImplemented(); return;
            }
            result.success(null);
        });
    }

    private Size resize(MethodCall call) {
        int width = call.argument("width");
        int height = call.argument("height");
        entry.surfaceTexture().setDefaultBufferSize(width, height);
        return new Size(width, height);
    }

    private void close() {
        if (entry == null) return;
        SurfaceTextureEntry previous = entry;
        entry = null;
        owner = null;
        Engine.INSTANCE.close(previous);
    }

    void detach() {
        channel.setMethodCallHandler(null);
        close();
    }

    // Servo 0.9 has a global callback and thread-local app, with no shutdown JNI.
    // Keep one render thread, never retain an Activity or Flutter engine here.
    private static final class Engine implements JNIServo.Callbacks, Choreographer.FrameCallback {
        static final Engine INSTANCE = new Engine();
        private final Handler main = new Handler(Looper.getMainLooper());
        private final Handler thread;
        private JNIServo jni;
        private Surface surface;
        private String failure;

        private Engine() {
            HandlerThread worker = new HandlerThread("ServoGL");
            worker.start();
            thread = new Handler(worker.getLooper());
        }

        void open(Context context, Surface target, Size size, String url,
                  java.util.function.Consumer<String> done) {
            thread.post(() -> {
                surface = target;
                if (failure == null) {
                    try {
                        if (jni == null) {
                            jni = new JNIServo();
                            jni.init(context, null, url, null, false, this);
                            jni.addPlatformWindow(size, context.getResources().getDisplayMetrics().density, target);
                        } else {
                            jni.resumePainting(target, size);
                            jni.loadUri(url);
                        }
                        Choreographer.getInstance().postFrameCallback(this);
                    } catch (RuntimeException | LinkageError error) {
                        failure = error.toString();
                    }
                }
                String error = failure;
                main.post(() -> done.accept(error));
            });
        }

        void close(SurfaceTextureEntry previous) {
            thread.post(() -> {
                Choreographer.getInstance().removeFrameCallback(this);
                if (failure == null) jni.pausePainting();
                surface.release();
                surface = null;
                main.post(previous::release);
            });
        }

        @Override public void doFrame(long time) {
            jni.doFrame();
            Choreographer.getInstance().postFrameCallback(this);
        }

        @Override public void wakeup() {
            thread.post(() -> {
                if (surface != null && failure == null) jni.performUpdates();
            });
        }

        @Override public void onAlert(String message) {}
        @Override public void onLoadStarted() {}
        @Override public void onLoadEnded() {}
        @Override public void onTitleChanged(String title) {}
        @Override public void onUrlChanged(String url) {}
        @Override public void onHistoryChanged(boolean back, boolean forward) {}
        @Override public void onImeShow() {}
        @Override public void onImeHide() {}
    }
}
