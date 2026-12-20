import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_servo/android_servo_preview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('flutter_servo/android_preview');
  const html = '<p>A & B #1</p>';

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
