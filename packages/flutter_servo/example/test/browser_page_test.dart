import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_servo/flutter_servo.dart';
import 'package:flutter_servo_example/main.dart';
import 'package:flutter_servo_example/demos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('flutter_servo');

  test('file filters accept GPS and camera extensions, not picker syntax', () {
    expect(uploadExtensions(['fit', 'GPX', 'jpg', 'JPG']), [
      'fit',
      'FIT',
      'gpx',
      'GPX',
      'jpg',
      'JPG',
    ]);
    expect(uploadExtensions([]), isNull);
    expect(uploadExtensions(['gpx', '*.*']), isNull);
    expect(uploadExtensions(['jpg;*.png']), isNull);
    expect(uploadExtensions(['image/*']), isNull);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testServoWidgets('browser shows and acknowledges a page alert', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final replies = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'createTexture' || call.method == 'resizeTexture') {
        return 1;
      }
      if (call.method == 'respondToControl') {
        replies.add(jsonDecode(call.arguments as String) as Map);
      }
      return true;
    });
    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump();
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(
          'embedderControl',
          jsonEncode({
            'type': 'scriptDialog',
            'kind': 'alert',
            'id': 42,
            'message': 'Hello',
            'default': '',
          }),
        ),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
    expect(replies.last, {
      'type': 'scriptDialog',
      'id': 42,
      'accept': true,
      'value': '',
    });
    await tester.pumpWidget(const SizedBox());
  });

  testServoWidgets(
    'F12 shows page logs and runs JavaScript in the active tab',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final commands = <Map>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'createTexture' || call.method == 'resizeTexture') {
          return 1;
        }
        if (call.method == 'respondToControl') {
          commands.add(jsonDecode(call.arguments as String) as Map);
        }
        return true;
      });
      await tester.pumpWidget(const ServoBrowserApp());
      await tester.pump();
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(
            'embedderControl',
            jsonEncode({
              'type': 'console',
              'tab': 0,
              'level': 'warn',
              'text': 'example warning',
            }),
          ),
        ),
        (_) {},
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.f12);
      await tester.pump();
      await tester.pump();
      expect(find.text('example warning'), findsOneWidget);
      final prompt = find.widgetWithText(
        TextField,
        'Run JavaScript in this tab',
      );
      expect(tester.widget<TextField>(prompt).focusNode!.hasFocus, isTrue);
      await tester.enterText(prompt, '6*7');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(commands.last, {
        'type': 'evaluateConsole',
        'tab': 0,
        'script': '6*7',
      });
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        '6*7',
      );
      await tester.tap(find.byTooltip('Clear console'));
      await tester.pump();
      expect(find.text('example warning'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f12);
      await tester.pump();
      expect(find.text('Console'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final link in [
    null,
    'javascript:alert(1)',
    'https://example.org/demo',
  ]) {
    testServoWidgets('blocked popup with hover status $link', (tester) async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'createTexture' || call.method == 'resizeTexture') {
          return 1;
        }
        return true;
      });
      Future<void> send(String type, [String? text]) async {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(
              'embedderControl',
              jsonEncode({'type': type, 'text': text}),
            ),
          ),
          (_) {},
        );
        await tester.pump();
      }

      await tester.pumpWidget(const ServoBrowserApp());
      await tester.pump();
      calls.clear();
      if (link != null) {
        await send('statusText', link);
        await tester.tap(
          find.byType(FlutterServoSurface),
          kind: PointerDeviceKind.mouse,
        );
        await send('statusText');
      }
      await send('popupBlocked');
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('Popup blocked.'), findsOneWidget);
      expect(calls.where((call) => call.method == 'selectTab'), isEmpty);
      final action = find.text('Open link in new tab');
      if (link == null || !link.startsWith('https:')) {
        expect(action, findsNothing);
      } else {
        await tester.tap(action);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(calls.where((call) => call.method == 'selectTab'), hasLength(1));
        expect(calls.lastWhere((call) => call.method == 'setUrl').arguments, [
          link,
        ]);
      }
    });
  }

  testServoWidgets('opens the configured startup URL', (tester) async {
    const url = 'https://example.org/start';
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          return true;
        });
    await tester.pumpWidget(const ServoBrowserApp(initialUrl: url));
    await tester.pump();
    expect(
      tester
          .widget<FlutterServoSurface>(find.byType(FlutterServoSurface))
          .onPickUploadFiles,
      isNotNull,
    );

    final navigation = calls.singleWhere((call) => call.method == 'setUrl');
    expect((navigation.arguments as List).first, url);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      url,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  if (Platform.isLinux || Platform.isWindows) {
    testServoWidgets(
      'tab shortcuts follow visual order and never reopen drafts',
      (tester) async {
        const url = 'https://example.org/start';
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'createTexture' ||
                  call.method == 'resizeTexture') {
                return 1;
              }
              return true;
            });
        await tester.pumpWidget(const ServoBrowserApp(initialUrl: url));
        await tester.pump();
        Future<void> ctrl(LogicalKeyboardKey key, {bool shift = false}) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          if (shift) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          await tester.sendKeyEvent(key);
          if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          await tester.pump();
        }

        void selected(int id) {
          expect(
            tester
                .widget<Semantics>(find.byKey(ValueKey('tab-$id')))
                .properties
                .selected,
            isTrue,
          );
        }

        await ctrl(LogicalKeyboardKey.equal);
        expect(find.text('110%'), findsOneWidget);
        await ctrl(LogicalKeyboardKey.keyT);
        expect(find.text('110%'), findsNothing);
        selected(1);
        expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
          isTrue,
        );
        await tester.enterText(find.byType(TextField), 'unfinished');
        await ctrl(LogicalKeyboardKey.tab);
        selected(0);
        expect(
          calls.lastWhere((c) => c.method.endsWith('WebView')).method,
          'focusWebView',
        );
        expect(find.text('110%'), findsOneWidget);
        await ctrl(LogicalKeyboardKey.tab, shift: true);
        selected(1);
        expect(find.text('unfinished'), findsOneWidget);
        await ctrl(LogicalKeyboardKey.keyL);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.text('about:blank'), findsOneWidget);
        await ctrl(LogicalKeyboardKey.pageUp, shift: true);
        selected(1);
        await ctrl(LogicalKeyboardKey.digit9);
        selected(0);
        await ctrl(LogicalKeyboardKey.digit1);
        selected(1);
        await ctrl(LogicalKeyboardKey.pageDown);
        selected(0);
        await tester.enterText(
          find.byType(TextField),
          'https://draft.invalid/',
        );
        await ctrl(LogicalKeyboardKey.keyW);
        selected(1);
        await ctrl(LogicalKeyboardKey.keyT, shift: true);
        selected(2);
        expect(
          calls
              .where((c) => c.method == 'setUrl')
              .map((c) => (c.arguments as List).first),
          [url, url],
        );
        await ctrl(LogicalKeyboardKey.f4);
        selected(1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testServoWidgets('tab menu targets the clicked tab without selecting it', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return switch (call.method) {
          'createTexture' || 'resizeTexture' => 1,
          _ => true,
        };
      });
      const url = 'https://example.org/';
      await tester.pumpWidget(const ServoBrowserApp(initialUrl: url));
      await tester.pump();
      Future<void> menu() async {
        await tester.tap(
          find.byKey(const ValueKey('tab-0')),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('Duplicate tab').hitTestable(), findsOneWidget);
      }

      await menu();
      await tester.tap(find.text('New tab'));
      await tester.pumpAndSettle();
      await menu();
      await tester.tap(find.text('Duplicate tab'));
      await tester.pump();
      await tester.pump();
      expect(
        (calls.lastWhere((c) => c.method == 'setUrl').arguments as List).first,
        url,
      );
      expect(find.byKey(const ValueKey('tab-2')), findsOneWidget);
      calls.clear();
      await menu();
      await tester.tap(find.text('Close tab'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('tab-0')), findsNothing);
      expect(calls.where((c) => c.method == 'selectTab'), isEmpty);
      expect(
        calls
            .where((c) => c.method == 'respondToControl')
            .map((c) => jsonDecode(c.arguments as String)),
        [
          {'type': 'closeBackgroundTab', 'id': 0},
        ],
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testServoWidgets('dragging a tab keeps the selected WebView', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'createTexture' ||
                call.method == 'resizeTexture') {
              return 1;
            }
            return true;
          });
      await tester.pumpWidget(
        const ServoBrowserApp(initialUrl: 'https://www.cbc.ca/'),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('New tab'));
      await tester.pump();
      final before = calls
          .where(
            (call) => ['selectTab', 'setUrl', 'setHtml'].contains(call.method),
          )
          .length;
      expect(
        tester.getCenter(find.text('cbc.ca')).dx,
        lessThan(tester.getCenter(find.text('New tab')).dx),
      );
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('tab-drag-0'))),
      );
      await tester.pump();
      final width = tester.getSize(find.byKey(const ValueKey('tab-0'))).width;
      await drag.moveBy(Offset(width * 0.75, 0));
      await tester.pump(const Duration(milliseconds: 300));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(
        tester.getCenter(find.text('New tab')).dx,
        lessThan(tester.getCenter(find.text('cbc.ca')).dx),
      );
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('tab-1')))
            .properties
            .selected,
        isTrue,
      );
      expect(
        calls.where(
          (call) => ['selectTab', 'setUrl', 'setHtml'].contains(call.method),
        ),
        hasLength(before),
      );
      await tester.tap(find.byTooltip('Close tab'));
      await tester.pump();
      expect(calls.lastWhere((call) => call.method == 'selectTab').arguments, [
        0,
        true,
      ]);
      expect(find.text('New tab'), findsNothing);
      expect(find.text('cbc.ca'), findsOneWidget);
      final reply = Completer<void>();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(
            'embedderControl',
            jsonEncode({'type': 'title', 'title': 'CBC News'}),
          ),
        ),
        (_) => reply.complete(),
      );
      await reply.future;
      await tester.pump();
      expect(find.text('CBC News'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testServoWidgets('links to Servo demos without fetching them at startup', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          return true;
        });
    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump();
    String content() => tester
        .widget<FlutterServoSurface>(find.byType(FlutterServoSurface))
        .content;
    expect(content(), startsWith('data:text/html'));
    expect(content(), contains('href="$servoDemosUrl"'));
    await tester.tap(find.byKey(const ValueKey('demos-menu')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Servo demos'));
    await tester.tap(find.text('Servo demos'));
    await tester.pump();
    expect(content(), servoDemosUrl);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final demo in BrowserDemo.values) {
    testServoWidgets('opens ${demo.id} as bundled HTML on a phone viewport', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'createTexture' ||
                call.method == 'resizeTexture') {
              return 1;
            }
            return true;
          });
      await tester.pumpWidget(const ServoBrowserApp());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('demos-menu')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(demo.label));
      await tester.runAsync(() async {
        // Resolve the real asset outside the fake-async widget clock.
        await rootBundle.loadString(demo.asset);
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final htmlCalls = calls.where((call) => call.method == 'setHtml');
      expect(find.byTooltip('Close sidebar'), findsNothing);
      expect(htmlCalls, isNotEmpty);
      expect(
        tester
            .widget<FlutterServoSurface>(find.byType(FlutterServoSurface))
            .onPickUploadFiles,
        isNotNull,
      );
      expect(
        (htmlCalls.last.arguments as List).first,
        contains('<title>Servo demo: ${demo.id}</title>'),
      );
      final html = (htmlCalls.last.arguments as List).first as String;
      final dataUrl = Uri.dataFromString(
        html,
        mimeType: 'text/html',
      ).toString();
      Future<void> reportNavigation(String url) async {
        final reply = Completer<void>();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('navigationStateChanged', [url, true, false]),
              ),
              (_) => reply.complete(),
            );
        await reply.future;
        await tester.pump();
      }

      String address() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      await reportNavigation('$dataUrl#section');
      expect(address(), 'demo:${demo.id}');
      await reportNavigation('https://example.org/');
      expect(address(), 'https://example.org/');
      // History back to a known demo should restore its readable alias.
      await reportNavigation(dataUrl);
      expect(address(), 'demo:${demo.id}');
      const unrelated = 'data:text/html,unrelated';
      await reportNavigation(unrelated);
      expect(address(), unrelated);
      calls.clear();
      await tester.enterText(find.byType(TextField), 'demo:missing');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      expect(calls.where((call) => call.method == 'setUrl'), isEmpty);
      expect(
        find.text('Unknown demo. Choose one from Embedding demos.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final nativeCrash in [true, false]) {
    testServoWidgets(
      nativeCrash
          ? 'offers retry after a native crash'
          : 'offers retry after a rejected load',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final calls = <MethodCall>[];
        var rejectLoad = !nativeCrash;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'createTexture' ||
                  call.method == 'resizeTexture') {
                return 1;
              }
              if (call.method == 'setUrl' && rejectLoad) {
                throw PlatformException(code: 'session-update-failed');
              }
              return true;
            });
        await tester.pumpWidget(const ServoBrowserApp());
        await tester.pump();
        await tester.pump();
        if (nativeCrash) {
          final reply = Completer<void>();
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('loadStateChanged', 3),
                ),
                (_) => reply.complete(),
              );
          await reply.future;
          await tester.pump();
        }
        expect(find.text('Page could not be rendered'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        rejectLoad = false;
        await tester.tap(find.text('Try Again'));
        await tester.pump();
        await tester.pump();
        expect(find.text('Page could not be rendered'), findsNothing);
        expect(calls.where((call) => call.method == 'setUrl'), hasLength(2));
        expect(calls.where((call) => call.method == 'reload'), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testServoWidgets('Ctrl+L focuses, replaces, and submits the address', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          return null;
        });

    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.byType(FlutterServoSurface));
    await tester.pump();
    calls.clear();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    final address = find.byType(EditableText);
    expect(address, findsOneWidget);
    expect(tester.widget<EditableText>(address).focusNode.hasFocus, isTrue);
    final controller = tester.widget<EditableText>(address).controller;
    expect(
      controller.selection,
      TextSelection(baseOffset: 0, extentOffset: controller.text.length),
    );
    expect(
      calls.where(
        (call) =>
            call.method == 'notifyKeyEvent' &&
            (call.arguments as List).first == 'L',
      ),
      isEmpty,
    );

    await tester.enterText(find.byType(TextField), 'example.com');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();

    final navigation = calls.lastWhere((call) => call.method == 'setUrl');
    expect(navigation.arguments, ['https://example.com']);
  });

  testServoWidgets('Ctrl+R reloads and immediately enters loading state', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          if (call.method == 'reload') {
            return true;
          }
          return null;
        });

    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.byType(FlutterServoSurface));
    await tester.pump();
    calls.clear();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(calls.where((call) => call.method == 'reload'), hasLength(1));
    expect(find.byTooltip('Loading page'), findsOneWidget);
  });

  for (final shortcut in [
    (LogicalKeyboardKey.f6, null),
    (LogicalKeyboardKey.keyD, LogicalKeyboardKey.altLeft),
    (LogicalKeyboardKey.keyK, LogicalKeyboardKey.controlLeft),
  ]) {
    testServoWidgets(
      'address shortcut ${shortcut.$1.keyLabel} works from webpage focus',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'createTexture' ||
                  call.method == 'resizeTexture') {
                return 1;
              }
              return true;
            });
        await tester.pumpWidget(const ServoBrowserApp());
        await tester.pump();
        await tester.tap(find.byType(FlutterServoSurface));
        await tester.pump();
        if (shortcut.$2 != null) await tester.sendKeyDownEvent(shortcut.$2!);
        await tester.sendKeyDownEvent(shortcut.$1);
        await tester.sendKeyUpEvent(shortcut.$1);
        if (shortcut.$2 != null) await tester.sendKeyUpEvent(shortcut.$2!);
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .focusNode
              .hasFocus,
          isTrue,
        );
      },
    );
  }

  for (final size in [const Size(360, 640), const Size(390, 844)]) {
    testServoWidgets(
      'browser chrome fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'createTexture' ||
                  call.method == 'resizeTexture') {
                return 1;
              }
              return null;
            });

        await tester.pumpWidget(const ServoBrowserApp());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));

        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.text('READY'), findsNothing);
        expect(find.text('Browser MVP'), findsNothing);
        expect(
          tester.getCenter(find.byType(TextField)).dy,
          lessThan(tester.getCenter(find.byTooltip('Back')).dy),
        );
        await tester.tap(find.byTooltip('Switch to mobile viewport'));
        await tester.pump();
        expect(find.byTooltip('Switch to desktop viewport'), findsOneWidget);
        expect(find.byKey(const ValueKey('bookmark-toggle')), findsOneWidget);
      },
    );
  }

  testServoWidgets('bookmarks open and can be removed in the docked sidebar', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          return null;
        });

    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    await tester.enterText(find.byType(TextField), 'https://richyoung.ca');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bookmark-toggle')));
    await tester.pump(const Duration(milliseconds: 100));

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getStringList('browser.bookmarks'), [
      'https://richyoung.ca',
    ]);

    calls.clear();
    await tester.tap(find.byKey(const ValueKey('bookmarks-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls.where((call) => call.method == 'createTexture'), isEmpty);
    final bookmarkItem = find.byKey(const ValueKey('https://richyoung.ca'));
    expect(bookmarkItem, findsOneWidget);
    await tester.tap(bookmarkItem);
    await tester.pump();

    final navigation = calls.lastWhere((call) => call.method == 'setUrl');
    expect(navigation.arguments, ['https://richyoung.ca']);

    calls.clear();
    await tester.tap(find.byTooltip('Remove https://richyoung.ca'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(preferences.getStringList('browser.bookmarks'), isEmpty);
    expect(calls.where((call) => call.method == 'setUrl'), isEmpty);
    expect(find.textContaining('Use the star'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.byTooltip('Close sidebar'), findsNothing);
  });

  testServoWidgets('restores persisted bookmarks', (tester) async {
    SharedPreferences.setMockInitialValues({
      'browser.bookmarks': ['https://servo.org'],
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'createTexture' ||
              call.method == 'resizeTexture') {
            return 1;
          }
          return null;
        });

    await tester.pumpWidget(const ServoBrowserApp());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'https://servo.org');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pump();

    final toggle = tester.widget<IconButton>(
      find.byKey(const ValueKey('bookmark-toggle')),
    );
    expect(toggle.tooltip, 'Remove bookmark');
  });
}

void testServoWidgets(String description, WidgetTesterCallback callback) {
  testWidgets(
    description,
    callback,
    variant: TargetPlatformVariant({TargetPlatform.linux}),
  );
}
