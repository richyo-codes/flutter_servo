import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_servo/android_servo_preview.dart';
import 'package:flutter_servo/flutter_servo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('flutter_servo/android_preview');
  const html = '<p>A & B #1</p>';

  testWidgets('Android Servo routes navigation, events and committed text', (
    tester,
  ) async {
    final controller = FlutterServoController();
    void pause() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    }

    void resume() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'create' ? 7 : true;
    });
    final states = <FlutterServoNavigationState>[];
    final loading = <bool>[];
    final titles = <String?>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: FlutterServoSurface.url(
            backend: FlutterServoBackend.androidServo,
            controller: controller,
            content: 'https://example.org/',
            fallback: const SizedBox(),
            onNavigationStateChanged: states.add,
            onLoadStateChanged: loading.add,
            onTitleChanged: titles.add,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final args = calls.single.arguments as Map;
    expect(args['url'], 'https://example.org/');
    Future<void> event(String method, Object value) async {
      await messenger.handlePlatformMessage(
        args['events'] as String,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, value)),
        (_) {},
      );
      await tester.pump();
    }

    expect(loading, [true]);
    await event('loading', true);
    await event('url', 'https://example.org/next');
    await event('history', [true, false]);
    await event('title', 'Example');
    await event('loading', false);
    expect(loading, [true, false]);
    expect(titles, ['Example']);
    expect(states.last.url, 'https://example.org/next');
    pause();
    await tester.pump(const Duration(minutes: 1));
    expect(calls.last.method, 'pause');
    expect(await controller.reload(), isFalse);
    resume();
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), ['create', 'pause', 'resume']);
    expect(calls.last.arguments['id'], 7);
    expect(loading, [true, false]);
    expect(await controller.goForward(), false);
    expect(await controller.goBack(), true);
    expect(loading.last, isTrue);
    expect(calls.last.method, 'goBack');
    await event('loading', false);
    expect(await controller.reload(), true);
    await event('ime', true);
    await tester.pump();
    tester.testTextInput.enterText('hello');
    await tester.pump();
    expect(calls.last.arguments['text'], 'hello');
    await event('ime', false);
    pause();
    controller.loadHtml(html);
    await tester.pump();
    expect(calls.last.method, 'pause');
    resume();
    await tester.pumpAndSettle();
    expect(calls.last.method, 'load');
    expect(calls.where((c) => c.method == 'create'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Android Servo refuses unsafe targets and unsupported policies before JNI',
    (tester) async {
      final errors = <String>[];
      for (final protected in [false, true]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(),
              child: FlutterServoSurface.url(
                backend: FlutterServoBackend.androidServo,
                content: protected ? 'https://example.org' : 'file:///private',
                allowNavigation: protected ? (_, _) => true : null,
                fallback: const SizedBox(),
                onError: (error) => errors.add(error.code),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(errors, ['invalid-url', 'unsupported-navigation-policy']);
    },
  );

  Widget preview(double width) => Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 2),
      child: Center(
        child: SizedBox(
          width: width,
          height: 100,
          child: const AndroidServoPreview(html: html),
        ),
      ),
    ),
  );

  testWidgets(
    'sends HTML, physical sizes and repeated touches to one texture',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return call.method == 'create' ? 7 : null;
      });
      await tester.pumpWidget(preview(200));
      await tester.pumpAndSettle();
      final args = calls.single.arguments as Map;
      expect(Uri.parse(args['url'] as String).data!.contentAsString(), html);
      expect(args['width'], 400);
      expect(args['height'], 200);
      final texture = find.byType(Texture);
      expect(tester.widget<Texture>(texture).textureId, 7);
      await tester.tap(texture);
      await tester.tap(texture);
      await tester.pump();
      final touches = calls.where((c) => c.method == 'touch');
      expect(touches.map((c) => c.arguments['phase']), [
        'down',
        'up',
        'down',
        'up',
      ]);
      expect(touches.first.arguments['x'], 200);
      expect(touches.first.arguments['y'], 100);
      await tester.pumpWidget(preview(150));
      expect(calls.last.method, 'resize');
      expect(calls.last.arguments['width'], 300);
      await tester.pumpWidget(const SizedBox());
      expect(calls.last.method, 'dispose');
      expect(calls.last.arguments['id'], 7);
    },
  );

  testWidgets('does not substitute WebView when Servo is missing', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      channel.name,
      (_) async => null,
    );
    await tester.pumpWidget(preview(200));
    await tester.pumpAndSettle();
    expect(find.textContaining('FLUTTER_SERVO_ANDROID_AAR'), findsOneWidget);
    expect(find.byType(Texture), findsNothing);
  });
}
