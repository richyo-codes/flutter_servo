import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_servo/flutter_servo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('WKWebView reports the title of two local documents', (
    tester,
  ) async {
    expect(defaultTargetPlatform, TargetPlatform.iOS);
    await FlutterServo.init();
    expect(
      resolveFlutterServoBackend(FlutterServoBackend.auto),
      FlutterServoBackend.webview,
    );
    final controller = FlutterServoController();
    String? title;
    String? error;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xffffffff),
        builder: (_, _) => FlutterServoSurface.html(
          controller: controller,
          content: '<title>First</title><p>First document</p>',
          fallback: const SizedBox.expand(),
          onTitleChanged: (value) => title = value,
          onError: (value) => error = value.toString(),
        ),
      ),
    );

    Future<void> expectTitle(String expected) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (title != expected &&
          error == null &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(error, isNull);
      expect(title, expected);
    }

    await expectTitle('First');
    controller.loadHtml('<title>Second</title><p>Second document</p>');
    await expectTitle('Second');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
