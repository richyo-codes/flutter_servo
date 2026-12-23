import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'backend.dart';
import 'flutter_servo_surface.dart';

class AndroidServoSurface extends StatefulWidget {
  const AndroidServoSurface({super.key, required this.config});
  final FlutterServoSurface config;

  @override
  State<AndroidServoSurface> createState() => AndroidServoSurfaceState();
}

class AndroidServoSurfaceState extends State<AndroidServoSurface>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('flutter_servo/android_preview');
  static int _next = 0;
  MethodChannel? _events;
  int? _id;
  Size? _size, _sent;
  bool _creating = false, _active = true, _back = false, _forward = false;
  bool _alertOpen = false;
  bool _loading = false;
  bool _pendingLoad = false;
  String? _error;
  String _url = '';
  int _revision = 0;
  Timer? _timer;
  final _focus = FocusNode();
  final _input = TextEditingController();
  FlutterServoSurface get config => widget.config;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resetInput();
    _input.addListener(_edited);
  }

  @override
  void didUpdateWidget(AndroidServoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.config;
    if (old.content != config.content ||
        old.contentType != config.contentType ||
        old.reloadRevision != config.reloadRevision ||
        (old.allowNavigation == null) != (config.allowNavigation == null)) {
      _revision++;
      _error = null;
      _pendingLoad = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pendingLoad) unawaited(_load());
      });
    }
    if (!config.enableInputPlumbing) _focus.unfocus();
  }

  String _target() {
    if (config.allowNavigation != null) {
      throw PlatformException(
        code: 'unsupported-navigation-policy',
        message: 'Android Servo cannot enforce navigation policy.',
      );
    }
    if (config.contentType == FlutterServoContentType.html) {
      return Uri.dataFromString(
        config.content,
        mimeType: 'text/html',
        encoding: utf8,
        base64: true,
      ).toString();
    }
    final uri = Uri.tryParse(config.content);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw PlatformException(
        code: 'invalid-url',
        message: 'Expected an HTTP(S) URL without credentials.',
      );
    }
    return uri.toString();
  }

  void _fail(PlatformException error) {
    if (!mounted) return;
    _close();
    setState(() => _error = error.message ?? error.code);
    config.onLoadStateChanged?.call(false);
    config.onLoadProgressChanged?.call(FlutterServoLoadProgress.failed);
    config.onError?.call(error);
  }

  Future<void> _load() async {
    if (!mounted || !_active || _creating) return;
    if (_id == null) return _sync();
    _pendingLoad = false;
    try {
      final url = _target();
      _progress(true, restart: true);
      await _channel.invokeMethod<void>('load', {'id': _id, 'url': url});
    } on PlatformException catch (e) {
      _fail(e);
    }
  }

  Future<bool> navigate(String command) async {
    if (!_active ||
        _id == null ||
        (command == 'goBack' && !_back) ||
        (command == 'goForward' && !_forward)) {
      return false;
    }
    _progress(true, restart: true);
    try {
      final accepted = await _channel.invokeMethod<bool>(command, {'id': _id});
      if (accepted == true) return true;
      if (mounted) _progress(false);
    } on PlatformException catch (error) {
      _fail(error);
    }
    return false;
  }

  void _progress(bool loading, {bool restart = false}) {
    if (_loading == loading && !restart) return;
    _loading = loading;
    _armTimeout();
    config.onLoadStateChanged?.call(loading);
    config.onLoadProgressChanged?.call(
      loading
          ? FlutterServoLoadProgress.started
          : FlutterServoLoadProgress.complete,
    );
  }

  void _armTimeout() {
    _timer?.cancel();
    final timeout = config.loadTimeout;
    if (_active && _loading && timeout != null) {
      _timer = Timer(
        timeout,
        () => _fail(
          PlatformException(
            code: 'load-timeout',
            message: 'Servo loading timed out.',
          ),
        ),
      );
    }
  }

  Future<void> _event(MethodCall call) async {
    if (!mounted || config.allowNavigation != null) return;
    switch (call.method) {
      case 'loading':
        _progress(call.arguments as bool);
      case 'title':
        config.onTitleChanged?.call(call.arguments as String?);
      case 'url':
        _url = call.arguments as String;
        _navigation();
      case 'history':
        final flags = call.arguments as List;
        _back = flags[0] as bool;
        _forward = flags[1] as bool;
        _navigation();
      case 'ime':
        if (!_active) return;
        if (call.arguments == true && config.enableInputPlumbing) {
          _resetInput();
          _focus.requestFocus();
        } else {
          _focus.unfocus();
        }
      case 'alert':
        if (!_active ||
            !config.enableJavaScriptDialogs ||
            _alertOpen ||
            Navigator.maybeOf(context) == null) {
          return;
        }
        _alertOpen = true;
        try {
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Web page message'),
              scrollable: true,
              content: Text(call.arguments as String),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        } finally {
          _alertOpen = false;
        }
    }
  }

  void _navigation() => config.onNavigationStateChanged?.call(
    FlutterServoNavigationState(
      url: _url,
      canGoBack: _back,
      canGoForward: _forward,
    ),
  );

  // JNIServo accepts key pairs, not composing ranges. Keep a sentinel so a
  // soft-keyboard deletion works even with an otherwise empty editing buffer.
  void _resetInput() {
    _input.value = const TextEditingValue(
      text: '\u200b',
      selection: TextSelection.collapsed(offset: 1),
    );
  }

  void _send(String text, int key) {
    if (!_active || _id == null || !config.enableInputPlumbing) return;
    unawaited(
      _channel.invokeMethod<void>('input', {
        'id': _id,
        'text': text,
        'key': key,
      }),
    );
  }

  void _edited() {
    final v = _input.value;
    if (!v.composing.isCollapsed || v.text == '\u200b') return;
    _send(v.text.replaceFirst(RegExp(r'^\u200b'), ''), v.text.isEmpty ? 67 : 0);
    _resetInput();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _active) {
      _active = false;
      _timer?.cancel();
      _focus.unfocus();
      if (_id == null) {
        _close();
      } else {
        unawaited(_channel.invokeMethod<void>('pause', {'id': _id}));
      }
    } else if (state == AppLifecycleState.resumed && !_active) {
      _active = true;
      unawaited(_resume());
    }
  }

  Future<void> _resume() async {
    final size = _size;
    final id = _id;
    if (id == null || size == null) return _sync();
    _sent = size;
    try {
      await _channel.invokeMethod<void>('resume', {
        'id': id,
        'width': size.width.round(),
        'height': size.height.round(),
      });
      if (!mounted || !_active || _id != id) return;
      _armTimeout();
      if (_pendingLoad) await _load();
    } on PlatformException catch (error) {
      _fail(error);
    }
  }

  void _close() {
    _timer?.cancel();
    _loading = false;
    _focus.unfocus();
    _events?.setMethodCallHandler(null);
    _events = null;
    if (BackendSession.webview == navigate) BackendSession.webview = null;
    final id = _id;
    _id = null;
    _sent = null;
    if (id != null) {
      unawaited(_channel.invokeMethod<void>('dispose', {'id': id}));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    _focus.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    final size = _size;
    if (!mounted ||
        !_active ||
        _creating ||
        size == null ||
        size == _sent ||
        _error != null) {
      return;
    }
    _sent = size;
    final dimensions = {
      'width': size.width.round(),
      'height': size.height.round(),
    };
    try {
      if (_id != null) {
        await _channel.invokeMethod<void>('resize', {'id': _id, ...dimensions});
        return;
      }
      final url = _target();
      final revision = _revision;
      _pendingLoad = false;
      _progress(true);
      final events = MethodChannel('flutter_servo/android_preview/${_next++}');
      _events = events;
      events.setMethodCallHandler(_event);
      _creating = true;
      final id = await _channel.invokeMethod<int>('create', {
        ...dimensions,
        'url': url,
        'events': events.name,
      });
      _creating = false;
      if (id == null) throw PlatformException(code: 'servo-init');
      if (!mounted || !_active || _events != events) {
        await _channel.invokeMethod<void>('dispose', {'id': id});
        if (mounted && _active) await _sync();
        return;
      }
      setState(() => _id = id);
      if (config.controller == null) BackendSession.webview = navigate;
      if (revision != _revision) await _load();
      if (_size != size) await _sync();
    } on MissingPluginException {
      _fail(
        PlatformException(
          code: 'unsupported-backend',
          message: 'Build with FLUTTER_SERVO_ANDROID_AAR to use Servo.',
        ),
      );
    } on PlatformException catch (e) {
      _fail(e);
    } finally {
      _creating = false;
    }
  }

  void _touch(String phase, PointerEvent event) {
    if (!_active || _id == null) return;
    final scale = MediaQuery.devicePixelRatioOf(context);
    unawaited(
      _channel.invokeMethod<void>('touch', {
        'id': _id,
        'phase': phase,
        'pointer': event.pointer,
        'x': event.localPosition.dx * scale,
        'y': event.localPosition.dy * scale,
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text(_error!));
    final scale = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest * scale;
        if (!size.isFinite || size.shortestSide < 1) {
          return const SizedBox.shrink();
        }
        if (size != _size) {
          _size = size;
          WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
        }
        final id = _id;
        if (id == null) return const SizedBox.expand();
        return Stack(
          fit: StackFit.expand,
          children: [
            if (config.enableInputPlumbing)
              Offstage(
                child: EditableText(
                  controller: _input,
                  focusNode: _focus,
                  style: const TextStyle(),
                  cursorColor: const Color(0xff000000),
                  backgroundCursorColor: const Color(0xffffffff),
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  onSubmitted: (_) => _send('', 66),
                  onEditingComplete: () {},
                ),
              ),
            IgnorePointer(
              ignoring: !config.enableInputPlumbing,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) => _touch('down', event),
                onPointerMove: (event) => _touch('move', event),
                onPointerUp: (event) => _touch('up', event),
                onPointerCancel: (event) => _touch('cancel', event),
                child: Texture(textureId: id),
              ),
            ),
          ],
        );
      },
    );
  }
}
