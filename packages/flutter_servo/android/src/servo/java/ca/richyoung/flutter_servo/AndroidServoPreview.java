package ca.richyoung.flutter_servo;

import android.content.Context;
import android.net.Uri;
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
                if (!validTarget(url)) {
                    result.error("invalid-url", "Expected HTTP(S) or local HTML.", null);
                    return;
                }
                String eventName = call.argument("events");
                MethodChannel events = new MethodChannel(binding.getBinaryMessenger(), eventName);
                owner = this;
                entry = binding.getTextureRegistry().createSurfaceTexture();
                Size size = resize(call);
                Surface surface = new Surface(entry.surfaceTexture());
                Context context = binding.getApplicationContext();
                long id = entry.id();
                Engine.INSTANCE.open(context, surface, size, url, events, error -> {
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
                case "pause":
                    engine.thread.post(engine::pause);
                    break;
                case "resume":
                    Size resumedSize = resize(call);
                    engine.thread.post(() -> engine.resume(resumedSize));
                    break;
                case "load":
                    String url = call.argument("url");
                    if (!validTarget(url)) {
                        result.error("invalid-url", "Expected HTTP(S) or local HTML.", null);
                        return;
                    }
                    engine.thread.post(() -> engine.jni.loadUri(url));
                    break;
                case "goBack":
                    engine.thread.post(() -> engine.jni.goBack());
                    break;
                case "goForward":
                    engine.thread.post(() -> engine.jni.goForward());
                    break;
                case "reload":
                    engine.thread.post(() -> engine.jni.reload());
                    break;
                case "input":
                    String text = call.argument("text");
                    int key = call.argument("key");
                    engine.thread.post(() -> {
                        if (key != 0) engine.key(key, 0);
                        text.codePoints().forEach(c -> engine.key(0, c));
                    });
                    break;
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
            result.success(true);
        });
    }

    private static boolean validTarget(String url) {
        if (url == null) return false;
        if (url.startsWith("data:text/html;")) return true;
        Uri uri = Uri.parse(url);
        return ("https".equals(uri.getScheme()) || "http".equals(uri.getScheme()))
            && uri.getHost() != null && !uri.getHost().isEmpty() && uri.getUserInfo() == null;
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
        private boolean painting;
        private String failure;
        private volatile MethodChannel events;

        void key(int code, int unicode) {
            jni.keydown(code, unicode);
            jni.keyup(code, unicode);
        }

        private void emit(String method, Object value) {
            MethodChannel target = events;
            if (target != null) main.post(() -> {
                if (events == target) target.invokeMethod(method, value);
            });
        }

        private Engine() {
            HandlerThread worker = new HandlerThread("ServoGL");
            worker.start();
            thread = new Handler(worker.getLooper());
        }

        void open(Context context, Surface target, Size size, String url,
                  MethodChannel targetEvents, java.util.function.Consumer<String> done) {
            thread.post(() -> {
                events = targetEvents;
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
                        painting = true;
                        Choreographer.getInstance().postFrameCallback(this);
                    } catch (RuntimeException | LinkageError error) {
                        failure = error.toString();
                    }
                }
                String error = failure;
                main.post(() -> done.accept(error));
            });
        }

        void pause() {
            if (!painting) return;
            painting = false;
            Choreographer.getInstance().removeFrameCallback(this);
            jni.pausePainting();
        }

        void resume(Size size) {
            if (painting || surface == null || failure != null) return;
            jni.resumePainting(surface, size);
            painting = true;
            jni.performUpdates();
            Choreographer.getInstance().postFrameCallback(this);
        }

        void close(SurfaceTextureEntry previous) {
            thread.post(() -> {
                events = null;
                pause();
                surface.release();
                surface = null;
                main.post(previous::release);
            });
        }

        @Override public void doFrame(long time) {
            if (!painting) return;
            jni.doFrame();
            Choreographer.getInstance().postFrameCallback(this);
        }

        @Override public void wakeup() {
            thread.post(() -> {
                if (painting) jni.performUpdates();
            });
        }

        @Override public void onAlert(String message) { emit("alert", message); }
        @Override public void onLoadStarted() { emit("loading", true); }
        @Override public void onLoadEnded() { emit("loading", false); }
        @Override public void onTitleChanged(String title) { emit("title", title); }
        @Override public void onUrlChanged(String url) { emit("url", url); }
        @Override public void onHistoryChanged(boolean back, boolean forward) {
            emit("history", java.util.Arrays.asList(back, forward));
        }
        @Override public void onImeShow() { emit("ime", true); }
        @Override public void onImeHide() { emit("ime", false); }
    }
}
