import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Experimental Android ARM64 Servo texture for trusted local HTML only.
///
/// Requires the optional Servo AAR. This is not a sandbox: HTML can execute
/// scripts and initiate network requests. Mount only one preview per process.
class AndroidServoPreview extends StatelessWidget {
  const AndroidServoPreview({super.key, required this.html});

  final String html;

  @override
  Widget build(BuildContext context) =>
      _Preview(key: ValueKey(html), html: html);
}

class _Preview extends StatefulWidget {
  const _Preview({super.key, required this.html});
  final String html;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> with WidgetsBindingObserver {
  static const _channel = MethodChannel('flutter_servo/android_preview');
  int? _id;
  Size? _size;
  Size? _sent;
  bool _creating = false;
  bool _active = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      setState(() {
        _active = false;
        _close();
      });
    } else if (state == AppLifecycleState.resumed && !_active) {
      setState(() => _active = true);
      unawaited(_sync());
    }
  }

  void _close() {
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
    super.dispose();
  }

  Future<void> _sync() async {
    final size = _size;
    if (!mounted || !_active || _creating || size == null || size == _sent) {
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
      _creating = true;
      final id = await _channel.invokeMethod<int>('create', {
        ...dimensions,
        'url': Uri.dataFromString(
          widget.html,
          mimeType: 'text/html',
          encoding: utf8,
          base64: true,
        ).toString(),
      });
      _creating = false;
      _id = id;
      if (!mounted || !_active) {
        _close();
        return;
      }
      setState(() {});
      if (_size != size) await _sync();
    } on MissingPluginException {
      if (mounted) {
        setState(
          () => _error = 'Build with FLUTTER_SERVO_ANDROID_AAR to use Servo.',
        );
      }
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.message ?? error.code);
    }
  }

  void _touch(String phase, PointerEvent event) {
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
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) => _touch('down', event),
          onPointerMove: (event) => _touch('move', event),
          onPointerUp: (event) => _touch('up', event),
          onPointerCancel: (event) => _touch('cancel', event),
          child: Texture(textureId: id),
        );
      },
    );
  }
}
