import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'servo_text_input.dart';
import 'servo_select.dart';
import 'servo_page_semantics.dart';
import 'backend.dart';
import 'android_servo_surface.dart';
import 'mobile_webview.dart';

enum FlutterServoContentType {
  url('setUrl'),
  html('setHtml');

  const FlutterServoContentType(this.methodName);

  final String methodName;
}

enum FlutterServoLoadProgress { started, firstFrame, complete, failed }

class FlutterServoNavigationState {
  const FlutterServoNavigationState({
    required this.url,
    required this.canGoBack,
    required this.canGoForward,
  });

  final String url;
  final bool canGoBack;
  final bool canGoForward;
}

/// Imperative controls for one mounted [FlutterServoSurface].
///
/// Load and zoom requests update the surface on its next build. Use the
/// surface's progress and error callbacks to observe the result.
class FlutterServoController {
  /// Submit JavaScript to the active desktop tab. Results and exceptions arrive
  /// through onConsoleMessage. False means the command was not accepted.
  Future<bool> evaluateInConsole(String script, {int tab = 0}) async {
    final surface = _attached;
    if (_BackendSurfaceState._nativeOwner != surface ||
        surface._nativeKey.currentState?._textureId == null ||
        surface.widget.onConsoleMessage == null ||
        script.trim().isEmpty) {
      return false;
    }
    return await _FlutterServoSurfaceState._channel.invokeMethod<bool>(
          'respondToControl',
          jsonEncode({'type': 'evaluateConsole', 'script': script, 'tab': tab}),
        ) ??
        false;
  }

  _BackendSurfaceState? _surface;

  bool get isAttached => _surface != null;

  _BackendSurfaceState get _attached =>
      _surface ?? (throw StateError('FlutterServoController is not attached.'));

  void loadUrl(Uri url) =>
      _attached._load(FlutterServoContentType.url, url.toString());

  void loadHtml(String html) =>
      _attached._load(FlutterServoContentType.html, html);

  Future<bool> goBack() => _attached._navigate('goBack');

  /// Request keyboard focus for the attached desktop Servo surface.
  void requestFocus() {
    final state = _attached._nativeKey.currentState;
    if (state != null && state.widget.enableInputPlumbing) {
      state._focusNode.requestFocus();
    }
  }

  /// Select a persistent WebView in this texture (Linux and Windows Servo).
  /// Tab zero is the initial page. New IDs open about:blank.
  Future<bool> selectTab(int id, {bool closePrevious = false}) async {
    if (id < 0) throw RangeError.value(id);
    final surface = _attached;
    if ((defaultTargetPlatform != TargetPlatform.linux &&
            defaultTargetPlatform != TargetPlatform.macOS &&
            defaultTargetPlatform != TargetPlatform.windows) ||
        _BackendSurfaceState._nativeOwner != surface ||
        surface._nativeKey.currentState?._textureId == null) {
      return false;
    }
    surface._nativeKey.currentState?._clearTransient();
    return await _FlutterServoSurfaceState._channel.invokeMethod<bool>(
          'selectTab',
          [id, closePrevious],
        ) ??
        false;
  }

  Future<bool> goForward() => _attached._navigate('goForward');

  /// Close an inactive desktop tab without changing the active WebView.
  /// Returns false for an active or unknown ID, or an unsupported renderer.
  Future<bool> closeBackgroundTab(int id) async {
    if (id < 0) throw RangeError.value(id);
    final surface = _attached;
    if (_BackendSurfaceState._nativeOwner != surface ||
        surface._nativeKey.currentState?._textureId == null) {
      return false;
    }
    return await _FlutterServoSurfaceState._channel.invokeMethod<bool>(
          'respondToControl',
          jsonEncode({'type': 'closeBackgroundTab', 'id': id}),
        ) ??
        false;
  }

  Future<bool> reload() => _attached._navigate('reload');

  /// Request removal of cookies across the backend's cookie store, not just
  /// the displayed origin. This is not an isolated browsing session.
  Future<void> clearCookies() => _attached._clearData(null);

  /// Request removal of cookies and local/session web storage for a Servo
  /// site name. Does not remove HTTP cache, IndexedDB, or downloaded files.
  Future<void> clearSiteData(String site) => _attached._clearData(site);

  /// Set desktop page zoom between 0.5 and 3.0.
  void setZoom(double zoom) => _attached._setZoom(zoom);
}

class FlutterServoSurface extends StatefulWidget {
  FlutterServoSurface._copy(
    FlutterServoSurface config, {
    super.key,
    FlutterServoContentType? contentTypeOverride,
    String? contentOverride,
    int? reloadRevisionOverride,
    double? zoomOverride,
  }) : contentType = contentTypeOverride ?? config.contentType,
       content = contentOverride ?? config.content,
       fallback = config.fallback,
       enableInputPlumbing = config.enableInputPlumbing,
       enableContextMenu = config.enableContextMenu,
       enableJavaScriptDialogs = config.enableJavaScriptDialogs,
       enableBeforeUnload = config.enableBeforeUnload,
       onLoadStateChanged = config.onLoadStateChanged,
       onLoadProgressChanged = config.onLoadProgressChanged,
       onLoadPercentChanged = config.onLoadPercentChanged,
       onNavigationStateChanged = config.onNavigationStateChanged,
       onWheelZoom = config.onWheelZoom,
       onError = config.onError,
       onTitleChanged = config.onTitleChanged,
       onFaviconChanged = config.onFaviconChanged,
       onConsoleMessage = config.onConsoleMessage,
       onStatusTextChanged = config.onStatusTextChanged,
       onPopupBlocked = config.onPopupBlocked,
       onDownloadRequested = config.onDownloadRequested,
       allowGeolocation = config.allowGeolocation,
       onPermissionDenied = config.onPermissionDenied,
       onPickUploadFiles = config.onPickUploadFiles,
       allowNavigation = config.allowNavigation,
       loadTimeout = config.loadTimeout,
       reloadRevision = reloadRevisionOverride ?? config.reloadRevision,
       pageZoom = zoomOverride ?? config.pageZoom,
       controller = config.controller,
       backend = config.backend;

  const FlutterServoSurface.url({
    super.key,
    required this.content,
    required this.fallback,
    this.enableInputPlumbing = true,
    this.enableContextMenu = false,
    this.enableJavaScriptDialogs = false,
    this.enableBeforeUnload = false,
    this.onLoadStateChanged,
    this.onLoadProgressChanged,
    this.onLoadPercentChanged,
    this.onNavigationStateChanged,
    this.onWheelZoom,
    this.onError,
    this.onTitleChanged,
    this.onFaviconChanged,
    this.onConsoleMessage,
    this.onStatusTextChanged,
    this.onPopupBlocked,
    this.onDownloadRequested,
    this.allowGeolocation,
    this.onPermissionDenied,
    this.onPickUploadFiles,
    this.allowNavigation,
    this.loadTimeout = const Duration(seconds: 30),
    this.reloadRevision = 0,
    this.pageZoom = 1.0,
    this.controller,
    this.backend,
  }) : assert(pageZoom >= 0.5 && pageZoom <= 3.0),
       contentType = FlutterServoContentType.url;

  const FlutterServoSurface.html({
    super.key,
    required this.content,
    required this.fallback,
    this.enableInputPlumbing = true,
    this.enableContextMenu = false,
    this.enableJavaScriptDialogs = false,
    this.enableBeforeUnload = false,
    this.onLoadStateChanged,
    this.onLoadProgressChanged,
    this.onLoadPercentChanged,
    this.onNavigationStateChanged,
    this.onWheelZoom,
    this.onError,
    this.onTitleChanged,
    this.onFaviconChanged,
    this.onConsoleMessage,
    this.onStatusTextChanged,
    this.onPopupBlocked,
    this.onDownloadRequested,
    this.allowGeolocation,
    this.onPermissionDenied,
    this.onPickUploadFiles,
    this.allowNavigation,
    this.loadTimeout = const Duration(seconds: 30),
    this.reloadRevision = 0,
    this.pageZoom = 1.0,
    this.controller,
    this.backend,
  }) : assert(pageZoom >= 0.5 && pageZoom <= 3.0),
       contentType = FlutterServoContentType.html;

  final FlutterServoContentType contentType;

  final String content;
  final Widget fallback;
  final bool enableInputPlumbing;

  /// Shows Servo's page-specific context menu; requires a Material host.
  final bool enableContextMenu;

  /// Allow desktop Servo pages to request alert, confirm, and prompt modals.
  /// Enable only for trusted content. Does not enable popup windows.
  final bool enableJavaScriptDialogs;

  /// Show a leave-page confirmation when desktop Servo requests one.
  /// Does not intercept host loads, tab closure, or application shutdown.
  final bool enableBeforeUnload;
  final ValueChanged<bool>? onLoadStateChanged;
  final ValueChanged<FlutterServoLoadProgress>? onLoadProgressChanged;

  /// OS WebView's estimated progress (0-100), not a completion signal.
  /// Desktop Servo reports milestones only and never invents a percentage.
  final ValueChanged<int>? onLoadPercentChanged;
  final ValueChanged<FlutterServoNavigationState>? onNavigationStateChanged;

  /// Optional desktop Ctrl+wheel handler: +1 zooms in, -1 zooms out.
  /// Without a handler, Ctrl+wheel is forwarded to Servo like other scrolling.
  final ValueChanged<int>? onWheelZoom;
  final ValueChanged<PlatformException>? onError;
  final ValueChanged<String?>? onTitleChanged;

  /// Desktop Servo page icon as PNG bytes, or null to clear it.
  final ValueChanged<Uint8List?>? onFaviconChanged;

  /// Desktop Servo status text, such as the hovered link destination.
  final ValueChanged<String?>? onStatusTextChanged;

  /// Opt in to desktop page logs and developer console evaluation results.
  final void Function(int tab, String level, String text)? onConsoleMessage;

  /// Desktop notification, not an authorization prompt. Servo does not supply
  /// the requested URL. Repeated requests may produce one notification.
  final VoidCallback? onPopupBlocked;

  /// Android download notification. No file is saved. Only credential-free
  /// HTTPS destinations are surfaced; MIME type and length are untrusted hints.
  /// The initiating frame's origin is unknown. Apply a separate destination
  /// policy before fetching a file; this callback does not authorize it.
  final void Function(Uri url, String? mimeType, int? contentLength)?
  onDownloadRequested;

  /// Android WebView only. Receives the requesting HTTPS origin, not the URL
  /// of the top-level page. A grant is not retained across pages.
  final bool Function(Uri origin)? allowGeolocation;

  /// Reports backend-specific feature names after denying a permission request
  /// whose requesting origin is unavailable. Not a grant callback.
  final ValueChanged<Set<String>>? onPermissionDenied;

  /// Upload picker. Filters are untrusted display hints. Return only files
  /// explicitly chosen by the user: local file URIs on desktop, content URIs
  /// on Android, or [] to cancel.
  final Future<List<Uri>> Function(List<String> acceptTypes, bool multiple)?
  onPickUploadFiles;

  /// Authorize host URL loads and navigation requests reported by the OS
  /// WebView. Raw HTML loads are disabled when a policy is installed.
  /// Desktop reports null frame scope for Servo-originated requests. Mount
  /// a fresh surface when switching between protected and unrestricted mode.
  final bool Function(Uri url, bool? isMainFrame)? allowNavigation;

  /// Maximum wait for completion after native loading starts; null disables it.
  final Duration? loadTimeout;
  final int reloadRevision;

  /// Desktop Servo page zoom, from 0.5 to 3.0. The OS WebView ignores this.
  final double pageZoom;
  final FlutterServoController? controller;
  final FlutterServoBackend? backend;

  @override
  State<FlutterServoSurface> createState() => _BackendSurfaceState();
}

class _BackendSurfaceState extends State<FlutterServoSurface> {
  static _BackendSurfaceState? _nativeOwner;
  static final _waiting = <_BackendSurfaceState>{};

  void _releaseNative() {
    if (_nativeOwner != this) return;
    _nativeOwner = null;
    if (_waiting.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_nativeOwner != null) return;
      for (final surface in _waiting) {
        if (surface.mounted) surface.setState(() {});
      }
    });
  }

  final _nativeKey = GlobalKey<_FlutterServoSurfaceState>();
  late final bool _initialProtected;
  final _mobileKey = GlobalKey<MobileWebViewState>();
  final _androidKey = GlobalKey<AndroidServoSurfaceState>();
  bool _reportedUnsupported = false;
  FlutterServoBackend? _backend;
  FlutterServoContentType? _contentType;
  String? _content;
  double? _zoom;
  int _loadRevision = 0;

  @override
  void initState() {
    super.initState();
    _initialProtected = widget.allowNavigation != null;
    _attach(widget.controller);
  }

  void _attach(FlutterServoController? controller) {
    if (controller == null) return;
    if (controller._surface != null && controller._surface != this) {
      throw StateError(
        'A FlutterServoController can control only one surface.',
      );
    }
    controller._surface = this;
  }

  void _detach(FlutterServoController? controller) {
    if (controller?._surface == this) controller!._surface = null;
  }

  @override
  void didUpdateWidget(FlutterServoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _attach(widget.controller);
      _detach(oldWidget.controller);
      _contentType = null;
      _content = null;
      _zoom = null;
    }
    if (widget.content != oldWidget.content ||
        widget.contentType != oldWidget.contentType) {
      _contentType = null;
      _content = null;
    }
    if (widget.pageZoom != oldWidget.pageZoom) _zoom = null;
  }

  @override
  void dispose() {
    _detach(widget.controller);
    _waiting.remove(this);
    _releaseNative();
    super.dispose();
  }

  void _load(FlutterServoContentType type, String content) {
    if (_backend == null) throw StateError('No browser backend is available.');
    setState(() {
      _contentType = type;
      _content = content;
      _loadRevision++;
    });
  }

  void _setZoom(double zoom) {
    if (_backend != FlutterServoBackend.servo) {
      throw UnsupportedError('Page zoom requires the desktop Servo backend.');
    }
    if (!zoom.isFinite || zoom < 0.5 || zoom > 3.0) {
      throw ArgumentError.value(zoom, 'zoom', 'Must be between 0.5 and 3.0.');
    }
    setState(() => _zoom = zoom);
  }

  Future<bool> _navigate(String command) async {
    if (_backend == FlutterServoBackend.androidServo) {
      return await _androidKey.currentState?.navigate(command) ?? false;
    }
    if (_backend == FlutterServoBackend.webview) {
      return await _mobileKey.currentState?.navigate(command) ?? false;
    }
    final native = _nativeKey.currentState;
    if (_nativeOwner != this || native?._textureId == null) return false;
    return await _FlutterServoSurfaceState._channel.invokeMethod<bool>(
          command,
        ) ??
        false;
  }

  Future<void> _clearData(String? site) async {
    if (_backend == FlutterServoBackend.webview && site == null) {
      final mobile = _mobileKey.currentState;
      if (mobile == null) throw StateError('No active WebView.');
      await mobile.clearCookies();
      return;
    }
    if (_backend != FlutterServoBackend.servo || _nativeOwner != this) {
      throw UnsupportedError('This backend cannot clear the requested data.');
    }
    if (_nativeKey.currentState?._textureId == null) {
      throw StateError('No active Servo texture.');
    }
    if (site == null) {
      await _nativeKey.currentState!._clearCookiesConfirmed();
      return;
    }
    if (site.trim().isEmpty) throw ArgumentError.value(site);
    final accepted = await _FlutterServoSurfaceState._channel
        .invokeMethod<bool>(
          'respondToControl',
          jsonEncode({'type': 'clearSiteData', 'site': site}),
        );
    if (accepted != true) {
      final supported = await _FlutterServoSurfaceState._channel
          .invokeMethod<bool>(
            'respondToControl',
            jsonEncode({'type': 'supportsValidatedSiteClear'}),
          );
      if (supported == true) {
        throw ArgumentError.value(
          site,
          'site',
          'Expected a canonical hostname or IP literal, not a URL.',
        );
      }
      throw UnsupportedError('Native data operation unavailable.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final backend = resolveFlutterServoBackend(
      widget.backend ?? BackendSession.preference,
    );
    final nativeBusy =
        backend == FlutterServoBackend.servo &&
        _nativeOwner != null &&
        _nativeOwner != this;
    final modeChanged =
        backend == FlutterServoBackend.servo &&
        _initialProtected != (widget.allowNavigation != null);
    _backend = nativeBusy || modeChanged ? null : backend;
    if (nativeBusy) {
      _waiting.add(this);
    } else {
      _waiting.remove(this);
    }
    if (backend != FlutterServoBackend.servo || modeChanged) _releaseNative();
    if (backend == null || nativeBusy || modeChanged) {
      if (!_reportedUnsupported) {
        _reportedUnsupported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.onLoadStateChanged?.call(false);
          widget.onLoadProgressChanged?.call(FlutterServoLoadProgress.failed);
          widget.onError?.call(
            PlatformException(
              code: modeChanged
                  ? 'policy-remount-required'
                  : nativeBusy
                  ? 'servo-session-in-use'
                  : 'unsupported-backend',
              message: modeChanged
                  ? 'Mount a fresh surface to change policy mode.'
                  : nativeBusy
                  ? 'Only one desktop Servo surface can be mounted at a time.'
                  : 'The requested browser backend is unavailable on this platform.',
            ),
          );
        });
      }
      return widget.fallback;
    }
    _reportedUnsupported = false;
    final config = FlutterServoSurface._copy(
      widget,
      contentTypeOverride: _contentType,
      contentOverride: _content,
      reloadRevisionOverride: widget.reloadRevision + _loadRevision,
      zoomOverride: _zoom,
    );
    if (backend == FlutterServoBackend.servo) _nativeOwner = this;
    if (backend == FlutterServoBackend.androidServo) {
      return AndroidServoSurface(key: _androidKey, config: config);
    }
    return backend == FlutterServoBackend.webview
        ? MobileWebView(key: _mobileKey, config: config)
        : _NativeSurface(config, key: _nativeKey);
  }
}

class _NativeSurface extends FlutterServoSurface {
  _NativeSurface(super.config, {super.key}) : super._copy();

  @override
  State<FlutterServoSurface> createState() => _FlutterServoSurfaceState();
}

class _FlutterServoSurfaceState extends State<FlutterServoSurface> {
  static const MethodChannel _channel = MethodChannel('flutter_servo');
  static const Duration _deferredRefreshDelay = Duration(milliseconds: 32);
  static const Duration _refreshRetryDelay = Duration(milliseconds: 100);
  static const int _maxRefreshAttempts = 20;
  static const Duration _resizeSyncDelay = Duration(milliseconds: 40);
  static final Set<_FlutterServoSurfaceState> _loadStateListeners = {};

  final FocusNode _focusNode = FocusNode(debugLabel: 'flutter_servo_surface');
  int? _textureId;
  bool _hasFrame = false;
  MouseCursor _cursor = SystemMouseCursors.basic;
  Size? _logicalSize;
  double? _devicePixelRatio;
  int? _textureWidth;
  double? _appliedDisplayScale;
  double? _appliedPageZoom;
  int? _textureHeight;
  bool _syncQueued = false;
  bool _textureSyncInFlight = false;
  bool _textureSyncRequested = false;
  bool _loadFailed = false;
  Timer? _loadTimeoutTimer;
  bool _deferredRefreshQueued = false;
  bool _refreshInFlight = false;
  bool _refreshRequested = false;
  int _refreshAttemptsRemaining = 0;
  Timer? _deferredRefreshTimer;
  Timer? _resizeSyncTimer;
  bool _contentUpdateInFlight = false;
  bool _mouseMoveInFlight = false;
  bool _wheelInFlight = false;
  String? _lastRenderedContent;
  FlutterServoContentType? _lastRenderedContentType;
  int? _lastRenderedRevision;
  int? _activeMouseButton;
  Offset? _pendingMousePosition;
  Offset? _pendingWheelPosition;
  Offset _pendingWheelDelta = Offset.zero;
  int? _menuId;
  PopupRoute<int>? _menuRoute;
  final Set<PhysicalKeyboardKey> _imeKeys = {};
  List<Object?> _accessibilityNodes = const [];
  bool _accessibilityEnabled = false;
  late final ServoTextInput _textInput = ServoTextInput(
    sendComposition: (id, state, text) => _respondToControl({
      'type': 'composition',
      'id': id,
      'state': state,
      'text': text,
    }),
    sendEnter: () async {
      await _channel.invokeMethod<void>('notifyKeyEvent', ['Enter', '', true]);
      await _channel.invokeMethod<void>('notifyKeyEvent', ['Enter', '', false]);
    },
  );

  Future<void> _respondToControl(Map<String, Object?> response) async {
    await _channel.invokeMethod<bool>('respondToControl', jsonEncode(response));
  }

  static int _nextCookieRequest = 0;
  int? _cookieRequest;
  Completer<void>? _cookieCompletion;

  Future<void> _clearCookiesConfirmed() async {
    if (_cookieRequest != null) {
      throw StateError('Cookie deletion already pending.');
    }
    final id = ++_nextCookieRequest;
    final completion = Completer<void>();
    _cookieRequest = id;
    _cookieCompletion = completion;
    try {
      await Future.wait<void>([
        completion.future,
        _channel
            .invokeMethod<bool>(
              'respondToControl',
              jsonEncode({'type': 'clearCookiesConfirmed', 'id': id}),
            )
            .then((accepted) {
              if (accepted != true) {
                throw UnsupportedError(
                  'Native cookie confirmation unavailable.',
                );
              }
            }),
      ], eagerError: true).timeout(const Duration(seconds: 15));
    } finally {
      _cookieRequest = null;
      _cookieCompletion = null;
    }
  }

  void _onSemanticsChanged() {
    if (!SemanticsBinding.instance.semanticsEnabled &&
        _accessibilityNodes.isNotEmpty) {
      setState(() => _accessibilityNodes = const []);
    }
    _scheduleTextureSync();
  }

  Future<void> _syncAccessibility() async {
    final enable = SemanticsBinding.instance.semanticsEnabled;
    if (enable == _accessibilityEnabled) return;
    final accepted = await _channel.invokeMethod<bool>(
      'respondToControl',
      jsonEncode({'type': 'accessibilityEnabled', 'enabled': enable}),
    );
    if (mounted && accepted == true) _accessibilityEnabled = enable;
  }

  void _hideMenu() {
    final route = _menuRoute;
    _menuRoute = null;
    _menuId = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  Offset? _hover;
  String? _tip;
  int? _selectId;
  RawDialogRoute<List<int>>? _selectRoute;

  void _setTip(String? text) {
    if (_tip != text && mounted) setState(() => _tip = text);
  }

  void _clearTransient() {
    _dismissUnload();
    _setTip(null);
    final route = _selectRoute;
    _selectId = null;
    _selectRoute = null;
    if (route != null) {
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  Future<void> _showSelect(Map<String, dynamic> event) async {
    final id = event['id'] as int;
    _clearTransient();
    final navigator = Navigator.maybeOf(context);
    List<int>? selected;
    if (widget.enableInputPlumbing &&
        !_loadFailed &&
        navigator != null &&
        (event['items'] as List).isNotEmpty) {
      final surface = context.findRenderObject()! as RenderBox;
      final overlay =
          navigator.overlay!.context.findRenderObject()! as RenderBox;
      final scale = _devicePixelRatio ?? 1;
      final origin = surface.localToGlobal(
        Offset((event['x'] as num) / scale, (event['y'] as num) / scale),
      );
      final anchor =
          overlay.globalToLocal(origin) &
          Size(
            (event['width'] as num) / scale,
            (event['height'] as num) / scale,
          );
      _selectId = id;
      final route = RawDialogRoute<List<int>>(
        barrierLabel: 'Dismiss options',
        barrierColor: null,
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => ServoSelect(anchor: anchor, event: event),
      );
      _selectRoute = route;
      selected = await navigator.push(route);
      if (!mounted || _selectId != id) return;
      _selectRoute = null;
      _selectId = null;
    }
    await _respondToControl({'type': 'select', 'id': id, 'selected': selected});
  }

  void _handleControl(Map<String, dynamic> event) {
    switch (event['type']) {
      case 'console':
        widget.onConsoleMessage?.call(
          event['tab'] as int,
          event['level'] as String,
          event['text'] as String,
        );
      case 'beforeUnload':
        unawaited(_beforeUnload(event['id'] as int));
      case 'hideBeforeUnload':
        if (_unloadId == event['id']) _dismissUnload();
      case 'tooltip':
        if (_hover != null && !_loadFailed && widget.enableInputPlumbing) {
          _setTip(event['text'] as String?);
        }
      case 'select':
        unawaited(_showSelect(event));
      case 'hideSelect':
        if (_selectId == event['id']) _clearTransient();
      case 'cursor':
        final cursor = switch (event['cursor']) {
          'None' => SystemMouseCursors.none,
          'Pointer' => SystemMouseCursors.click,
          'ContextMenu' => SystemMouseCursors.contextMenu,
          'Help' => SystemMouseCursors.help,
          'Progress' => SystemMouseCursors.progress,
          'Wait' => SystemMouseCursors.wait,
          'Cell' => SystemMouseCursors.cell,
          'Crosshair' => SystemMouseCursors.precise,
          'Text' => SystemMouseCursors.text,
          'VerticalText' => SystemMouseCursors.verticalText,
          'Alias' => SystemMouseCursors.alias,
          'Copy' => SystemMouseCursors.copy,
          'Move' => SystemMouseCursors.move,
          'NoDrop' => SystemMouseCursors.noDrop,
          'NotAllowed' => SystemMouseCursors.forbidden,
          'Grab' => SystemMouseCursors.grab,
          'Grabbing' => SystemMouseCursors.grabbing,
          'EResize' => SystemMouseCursors.resizeRight,
          'NResize' => SystemMouseCursors.resizeUp,
          'NeResize' => SystemMouseCursors.resizeUpRight,
          'NwResize' => SystemMouseCursors.resizeUpLeft,
          'SResize' => SystemMouseCursors.resizeDown,
          'SeResize' => SystemMouseCursors.resizeDownRight,
          'SwResize' => SystemMouseCursors.resizeDownLeft,
          'WResize' => SystemMouseCursors.resizeLeft,
          'EwResize' => SystemMouseCursors.resizeLeftRight,
          'NsResize' => SystemMouseCursors.resizeUpDown,
          'NeswResize' => SystemMouseCursors.resizeUpRightDownLeft,
          'NwseResize' => SystemMouseCursors.resizeUpLeftDownRight,
          'ColResize' => SystemMouseCursors.resizeColumn,
          'RowResize' => SystemMouseCursors.resizeRow,
          'AllScroll' => SystemMouseCursors.allScroll,
          'ZoomIn' => SystemMouseCursors.zoomIn,
          'ZoomOut' => SystemMouseCursors.zoomOut,
          _ => SystemMouseCursors.basic,
        };
        if (_cursor != cursor) setState(() => _cursor = cursor);
      case 'accessibilityTree':
        if (event['nodes'] case final List<Object?> nodes
            when SemanticsBinding.instance.semanticsEnabled) {
          setState(() => _accessibilityNodes = nodes);
        }
      case 'contextMenu':
        unawaited(_showPageMenu(event));
      case 'title':
        widget.onTitleChanged?.call(event['title'] as String?);
      case 'favicon':
        final png = event['png'] as String?;
        widget.onFaviconChanged?.call(png == null ? null : base64Decode(png));
      case 'statusText':
        widget.onStatusTextChanged?.call(event['text'] as String?);
      case 'popupBlocked':
        widget.onPopupBlocked?.call();
      case 'redirectBlocked':
        _reportError(
          PlatformException(
            code: 'redirect-blocked',
            message: 'Protected desktop navigation cannot authorize this HTTP redirect.',
          ),
        );
      case 'permissionDenied':
        widget.onPermissionDenied?.call(
          Set.unmodifiable([event['feature'] as String]),
        );
      case 'cookiesCleared':
        if (_cookieRequest == event['id'] &&
            _cookieCompletion?.isCompleted == false) {
          _cookieCompletion!.complete();
        }
      case 'navigationRequest':
        unawaited(
          _respondToControl({
            'type': 'navigationDecision',
            'id': event['id'],
            'allow': _authorize(event['url'] as String, null),
          }),
        );
      case 'filePicker':
        unawaited(_pickUploadFiles(event));
      case 'scriptDialog':
        unawaited(_showScriptDialog(event));
      case 'hideScriptDialog':
        if (_scriptDialogId == event['id']) _dismissScriptDialog();
      case 'hideContextMenu':
        if (_menuId == event['id']) _hideMenu();
      case 'hideIme':
        _textInput.close();
      case 'ime':
        if (!_focusNode.hasFocus ||
            !widget.enableInputPlumbing ||
            _loadFailed) {
          return;
        }
        final box = context.findRenderObject()! as RenderBox;
        final scale = _devicePixelRatio ?? 1;
        _textInput.open(
          id: event['id'] as int,
          multiline: event['multiline'] == true,
          obscureText: event['inputType'] == 'Password',
          show: event['show'] == true,
          rect: Rect.fromLTWH(
            (event['x'] as num) / scale,
            (event['y'] as num) / scale,
            (event['width'] as num) / scale,
            (event['height'] as num) / scale,
          ),
          size: box.size,
          transform: box.getTransformTo(null),
        );
    }
  }

  int? _unloadId;
  DialogRoute<bool>? _unloadRoute;

  Future<void> _sendUnloadControl(Map<String, Object?> response) async {
    try {
      await _respondToControl(response);
    } on PlatformException {
      // The native session may already have been torn down.
    } on MissingPluginException {
      // Older backends do not implement the control channel.
    }
  }

  Future<void> _configureUnload(bool enabled) =>
      _sendUnloadControl({'type': 'confirmUnload', 'enabled': enabled});

  void _dismissUnload() {
    final route = _unloadRoute;
    _unloadRoute = null;
    _unloadId = null;
    if (route != null) {
      scheduleMicrotask(() {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }

  Future<void> _beforeUnload(int id) async {
    var leave = false;
    try {
      final navigator = Navigator.maybeOf(context);
      if (!widget.enableBeforeUnload ||
          _loadFailed ||
          navigator == null ||
          _unloadRoute != null) {
        return;
      }
      final route = DialogRoute<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Leave this page?'),
          content: const Text('Changes you made may not be saved.'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      _unloadId = id;
      _unloadRoute = route;
      final timer = Timer(const Duration(seconds: 30), () {
        if (_unloadId == id) _dismissUnload();
      });
      try {
        final decision = await navigator.push(route);
        leave = decision == true && mounted && _unloadId == id;
      } finally {
        timer.cancel();
        if (_unloadId == id) _dismissUnload();
      }
    } finally {
      // Servo waits synchronously for a decision, including on cancellation.
      await _sendUnloadControl({
        'type': 'beforeUnload',
        'id': id,
        'leave': leave,
      });
    }
  }

  int? _scriptDialogId;
  DialogRoute<bool>? _scriptDialogRoute;

  void _dismissScriptDialog() {
    final route = _scriptDialogRoute;
    _scriptDialogRoute = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  Future<void> _showScriptDialog(Map<String, dynamic> event) async {
    final id = event['id'] as int;
    final kind = event['kind'] as String;
    var value = event['default'] as String;
    var accept = false;
    if (mounted && widget.enableJavaScriptDialogs && _scriptDialogId == null) {
      final navigator = Navigator.maybeOf(context);
      if (navigator != null) {
        _scriptDialogId = id;
        final route = DialogRoute<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Web page ${kind == 'prompt' ? 'prompt' : 'message'}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event['message'] as String),
                if (kind == 'prompt')
                  TextFormField(
                    initialValue: value,
                    maxLength: 4096,
                    onChanged: (text) => value = text,
                    autofocus: true,
                  ),
              ],
            ),
            scrollable: true,
            actions: [
              if (kind != 'alert')
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        _scriptDialogRoute = route;
        final timeout = Timer(
          const Duration(seconds: 30),
          _dismissScriptDialog,
        );
        try {
          accept = await navigator.push(route) ?? false;
        } finally {
          timeout.cancel();
        }
        _scriptDialogId = null;
        _scriptDialogRoute = null;
      }
    }
    if (!mounted) return;
    try {
      await _respondToControl({
        'type': 'scriptDialog',
        'id': id,
        'accept': accept,
        'value': value,
      });
    } on PlatformException {
      // Navigation or teardown may already have canceled the native request.
    } on MissingPluginException {
      // Native engine is unavailable.
    }
  }

  Future<void> _pickUploadFiles(Map<String, dynamic> event) async {
    final picker = widget.onPickUploadFiles;
    final owner = widget.controller;
    var paths = <String>[];
    try {
      if (picker != null) {
        final files = await picker(
          List<String>.unmodifiable(event['filters'] as List),
          event['multiple'] == true,
        ).timeout(const Duration(minutes: 2));
        if (mounted &&
            widget.controller == owner &&
            widget.onPickUploadFiles == picker &&
            files.every(
              (f) =>
                  f.scheme == 'file' &&
                  f.authority.isEmpty &&
                  !f.hasQuery &&
                  !f.hasFragment,
            )) {
          paths = files.map((f) => f.toFilePath()).toList();
        }
      }
    } catch (_) {
      paths = [];
    }
    if (!mounted) return;
    try {
      await _respondToControl({
        'type': 'filePicker',
        'id': event['id'],
        'paths': paths,
      });
    } on PlatformException {
      // The native owner may already have dismissed the request.
    } on MissingPluginException {
      // The engine has shut down.
    }
  }

  bool _authorize(String value, bool? mainFrame) {
    final policy = widget.allowNavigation;
    final uri = Uri.tryParse(value);
    if (policy == null || uri == null || !uri.hasScheme) return false;
    try {
      return policy(uri, mainFrame);
    } catch (_) {
      return false;
    }
  }

  Future<void> _showPageMenu(Map<String, dynamic> event) async {
    final id = event['id'] as int;
    if (!widget.enableContextMenu ||
        !widget.enableInputPlumbing ||
        _loadFailed ||
        (event['items'] as List).isEmpty) {
      await _respondToControl({'type': 'contextMenu', 'id': id, 'index': null});
      return;
    }
    _hideMenu();
    _menuId = id;
    final surface = context.findRenderObject()! as RenderBox;
    final scale = _devicePixelRatio ?? 1;
    final globalPosition = surface.localToGlobal(
      Offset((event['x'] as num) / scale, (event['y'] as num) / scale),
    );
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = overlay.globalToLocal(globalPosition);
    final index = await showMenu<int>(
      context: context,
      requestFocus: false,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(minWidth: 176, maxWidth: 320),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final item in event['items'] as List)
          if (item['separator'] == true)
            const PopupMenuDivider(height: 9, indent: 10, endIndent: 10)
          else
            PopupMenuItem<int>(
              value: item['index'] as int,
              enabled: item['enabled'] == true,
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Builder(
                builder: (context) {
                  _menuRoute = ModalRoute.of(context) as PopupRoute<int>;
                  return Text(item['label'] as String);
                },
              ),
            ),
      ],
    );
    if (!mounted || _menuId != id) return;
    _menuRoute = null;
    _menuId = null;
    await _respondToControl({'type': 'contextMenu', 'id': id, 'index': index});
  }

  @override
  void initState() {
    super.initState();
    SemanticsBinding.instance.addSemanticsEnabledListener(_onSemanticsChanged);
    _loadStateListeners.add(this);
    if (_loadStateListeners.length == 1) {
      _channel.setMethodCallHandler(_handlePlatformMethodCall);
    }
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(
      _onSemanticsChanged,
    );
    if (_cookieCompletion?.isCompleted == false) {
      _cookieCompletion!.completeError(
        StateError('Surface closed before cookie deletion confirmation.'),
      );
    }
    _hideMenu();
    _tip = null;
    _clearTransient();
    _textInput.close();
    _loadTimeoutTimer?.cancel();
    scheduleMicrotask(_dismissScriptDialog);
    _deferredRefreshTimer?.cancel();
    _resizeSyncTimer?.cancel();
    _pendingMousePosition = null;
    _pendingWheelPosition = null;
    _loadStateListeners.remove(this);
    if (_loadStateListeners.isEmpty) {
      if (widget.enableBeforeUnload) unawaited(_configureUnload(false));
      if (_accessibilityEnabled) {
        unawaited(
          _respondToControl({'type': 'accessibilityEnabled', 'enabled': false})
              .onError<PlatformException>((_, _) {})
              .onError<MissingPluginException>((_, _) {}),
        );
      }
      _channel.setMethodCallHandler(null);
    }
    _focusNode.dispose();
    super.dispose();
  }

  static Future<void> _handlePlatformMethodCall(MethodCall call) async {
    if (call.method == 'textureReplaced') {
      final ids = call.arguments;
      if (ids is! List || ids.length != 2 || ids[0] is! int) return;
      final replacement = ids[1];
      if (replacement is! int || replacement < 0) return;
      for (final listener in _loadStateListeners.toList()) {
        if (listener.mounted && listener._textureId == ids[0]) {
          listener.setState(() => listener._textureId = replacement);
        }
      }
      return;
    }
    if (call.method == 'frameAvailable') {
      for (final listener in _loadStateListeners.toList()) {
        if (listener.mounted && !listener._hasFrame) {
          listener.setState(() => listener._hasFrame = true);
        }
      }
      return;
    }
    if (call.method == 'embedderControl') {
      final event =
          jsonDecode(call.arguments as String) as Map<String, dynamic>;
      for (final listener in _loadStateListeners.toList()) {
        if (listener.mounted) listener._handleControl(event);
      }
      return;
    }
    if (call.method == 'navigationStateChanged') {
      final arguments = call.arguments;
      if (arguments is! List ||
          arguments.length != 3 ||
          arguments[0] is! String ||
          arguments[1] is! bool ||
          arguments[2] is! bool) {
        throw PlatformException(
          code: 'invalid-navigation-state',
          message:
              'Expected [url, canGoBack, canGoForward] from the native plugin.',
        );
      }
      final state = FlutterServoNavigationState(
        url: arguments[0] as String,
        canGoBack: arguments[1] as bool,
        canGoForward: arguments[2] as bool,
      );
      for (final listener in _loadStateListeners.toList()) {
        if (listener.mounted) {
          listener.widget.onNavigationStateChanged?.call(state);
        }
      }
      return;
    }

    if (call.method != 'loadStateChanged') {
      throw MissingPluginException('Unhandled native method: ${call.method}');
    }

    final value = call.arguments;
    final FlutterServoLoadProgress progress;
    if (value is int &&
        value >= 0 &&
        value < FlutterServoLoadProgress.values.length) {
      progress = FlutterServoLoadProgress.values[value];
    } else if (value is bool) {
      progress = value
          ? FlutterServoLoadProgress.started
          : FlutterServoLoadProgress.complete;
    } else {
      throw PlatformException(
        code: 'invalid-load-state',
        message: 'Expected a load progress value from the native plugin.',
      );
    }

    for (final listener in _loadStateListeners.toList()) {
      if (listener.mounted) {
        if (progress == FlutterServoLoadProgress.failed) {
          listener._reportError(
            PlatformException(
              code: 'servo-crashed',
              message:
                  'Servo stopped rendering this page. Try loading it again.',
            ),
          );
          continue;
        }
        if (listener._loadFailed) {
          continue;
        }
        if (progress == FlutterServoLoadProgress.started) {
          listener._startLoadTimeout();
        } else if (progress == FlutterServoLoadProgress.complete) {
          listener._loadTimeoutTimer?.cancel();
          listener._loadTimeoutTimer = null;
        }
        listener.widget.onLoadProgressChanged?.call(progress);
        listener.widget.onLoadStateChanged?.call(
          progress != FlutterServoLoadProgress.complete,
        );
      }
    }
  }

  void _startLoadTimeout() {
    if (_loadTimeoutTimer != null || widget.loadTimeout == null) return;
    _loadTimeoutTimer = Timer(widget.loadTimeout!, () {
      if (mounted) {
        _reportError(
          PlatformException(
            code: 'servo-load-timeout',
            message: 'The page did not finish loading. Try again.',
          ),
        );
      }
    });
  }

  void _reportError(PlatformException error) {
    if (_loadFailed) return;
    _loadFailed = true;
    _clearTransient();
    _textInput.close();
    _hideMenu();
    _focusNode.unfocus();
    _pendingMousePosition = null;
    _pendingWheelPosition = null;
    _pendingWheelDelta = Offset.zero;
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = null;
    _deferredRefreshTimer?.cancel();
    _deferredRefreshQueued = false;
    _refreshRequested = false;
    widget.onLoadProgressChanged?.call(FlutterServoLoadProgress.failed);
    widget.onLoadStateChanged?.call(false);
    widget.onError?.call(error);
  }

  @override
  void didUpdateWidget(covariant FlutterServoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageZoom != widget.pageZoom) _scheduleTextureSync();
    if (_textureId != null &&
        (oldWidget.onConsoleMessage == null) !=
            (widget.onConsoleMessage == null)) {
      unawaited(
        _respondToControl({
          'type': 'enableConsole',
          'enabled': widget.onConsoleMessage != null,
        }),
      );
    }
    if (oldWidget.enableBeforeUnload != widget.enableBeforeUnload) {
      if (!widget.enableBeforeUnload) _dismissUnload();
      if (_textureId != null) {
        unawaited(_configureUnload(widget.enableBeforeUnload));
      }
    }
    if (oldWidget.enableInputPlumbing && !widget.enableInputPlumbing) {
      _clearTransient();
      _textInput.close();
      _focusNode.unfocus();
    }
    if (oldWidget.content != widget.content ||
        oldWidget.contentType != widget.contentType ||
        oldWidget.reloadRevision != widget.reloadRevision) {
      _clearTransient();
      _textInput.close();
      final retryingFailure = _loadFailed;
      _loadFailed = false;
      _loadTimeoutTimer?.cancel();
      _loadTimeoutTimer = null;
      // The plugin may suppress a repeated "started" value on a stalled retry.
      if (retryingFailure) _startLoadTimeout();
      _scheduleTextureSync();
      _queueDeferredTextureRefresh();
    }
  }

  void _queueDeferredTextureRefresh() {
    if (_loadFailed) return;
    _refreshAttemptsRemaining = _maxRefreshAttempts;
    _refreshRequested = true;
    _scheduleDeferredTextureRefresh(_deferredRefreshDelay);
  }

  void _scheduleDeferredTextureRefresh(Duration delay) {
    if (_deferredRefreshQueued) {
      return;
    }

    _deferredRefreshQueued = true;
    _deferredRefreshTimer?.cancel();
    _deferredRefreshTimer = Timer(delay, () async {
      _deferredRefreshQueued = false;
      if (!mounted ||
          _loadFailed ||
          _textureId == null ||
          widget.content.trim().isEmpty) {
        return;
      }
      if (_contentUpdateInFlight) {
        _scheduleDeferredTextureRefresh(_refreshRetryDelay);
        return;
      }
      if (_refreshInFlight) {
        _refreshRequested = true;
        return;
      }

      _refreshInFlight = true;
      _refreshRequested = false;
      var retry = false;
      try {
        await _channel.invokeMethod<bool>('refreshTexture');
      } on MissingPluginException {
        // The fallback remains visible on unsupported platforms.
      } on PlatformException {
        if (mounted && !_loadFailed && _refreshAttemptsRemaining > 0) {
          _refreshAttemptsRemaining--;
          retry = true;
        }
      } finally {
        _refreshInFlight = false;
        if (mounted && !_loadFailed && (retry || _refreshRequested)) {
          _scheduleDeferredTextureRefresh(
            retry ? _refreshRetryDelay : _deferredRefreshDelay,
          );
        }
      }
    });
  }

  Future<void> _sendFocusState(bool focused) {
    // The picker owns Flutter focus temporarily, but is part of this WebView.
    // Blurring Servo here would dismiss the very control we just presented.
    if (!focused && _selectRoute != null) return Future<void>.value();
    if (!focused) _textInput.close();
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    return _channel.invokeMethod<void>(
      focused ? 'focusWebView' : 'blurWebView',
    );
  }

  void _scheduleTextureSync() {
    if (_textureSyncInFlight) {
      _textureSyncRequested = true;
      return;
    }
    if (_syncQueued || _logicalSize == null || _devicePixelRatio == null) {
      return;
    }

    _syncQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _syncQueued = false;

      final logicalSize = _logicalSize;
      final devicePixelRatio = _devicePixelRatio;
      if (!mounted || logicalSize == null || devicePixelRatio == null) {
        return;
      }

      final width = math.max(1, (logicalSize.width * devicePixelRatio).round());
      final height = math.max(
        1,
        (logicalSize.height * devicePixelRatio).round(),
      );
      final dimensionsChanged =
          _textureWidth != width || _textureHeight != height;
      final pageZoom = widget.pageZoom;
      final scaleChanged =
          _appliedDisplayScale != devicePixelRatio ||
          _appliedPageZoom != pageZoom;
      if (_textureId != null &&
          dimensionsChanged &&
          (_resizeSyncTimer?.isActive ?? false)) {
        return;
      }

      _textureSyncInFlight = true;
      try {
        var textureId = _textureId;
        if (textureId == null || dimensionsChanged || scaleChanged) {
          textureId = await _channel.invokeMethod<int>(
            textureId == null ? 'createTexture' : 'resizeTexture',
            [width, height, devicePixelRatio, pageZoom],
          );
          _textureWidth = width;
          _textureHeight = height;
          _appliedDisplayScale = devicePixelRatio;
          _appliedPageZoom = pageZoom;
        }
        if (!mounted || textureId == null) {
          return;
        }

        if (_textureId != textureId) {
          setState(() {
            _textureId = textureId;
          });
        }

        final content = widget.content.trim();
        if (content.isEmpty) {
          return;
        }

        // Registration is sufficient for navigation. The fallback stays visible
        // until the renderer signals frameAvailable.
        if ((_lastRenderedContent != content ||
                _lastRenderedContentType != widget.contentType ||
                _lastRenderedRevision != widget.reloadRevision) &&
            !_contentUpdateInFlight) {
          final previousContent = _lastRenderedContent;
          final previousContentType = _lastRenderedContentType;
          final previousRevision = _lastRenderedRevision;
          _contentUpdateInFlight = true;
          _lastRenderedContent = content;
          _lastRenderedContentType = widget.contentType;
          _lastRenderedRevision = widget.reloadRevision;
          var loaded = false;
          try {
            final protected = widget.allowNavigation != null;
            if (protected &&
                (widget.contentType != FlutterServoContentType.url ||
                    !_authorize(content, true))) {
              throw PlatformException(
                code: 'navigation-denied',
                message: 'Host policy denied this load.',
              );
            }
            try {
              await _channel.invokeMethod<void>(
                protected ? 'setPolicyUrl' : widget.contentType.methodName,
                [content],
              );
            } on MissingPluginException {
              if (!protected) rethrow;
              throw PlatformException(
                code: 'unsupported-navigation-policy',
                message: 'Native policy unavailable.',
              );
            }
            if (mounted && widget.onConsoleMessage != null) {
              await _respondToControl({
                'type': 'enableConsole',
                'enabled': true,
              });
            }
            if (mounted && widget.enableBeforeUnload) {
              await _configureUnload(true);
            }
            loaded = true;
          } catch (_) {
            _lastRenderedContent = previousContent;
            _lastRenderedContentType = previousContentType;
            _lastRenderedRevision = previousRevision;
            rethrow;
          } finally {
            _contentUpdateInFlight = false;
            if (mounted && loaded) {
              _queueDeferredTextureRefresh();
            }
          }
        }
        if (mounted) await _syncAccessibility();
      } on MissingPluginException {
        if (!mounted) {
          return;
        }
        setState(() {
          _textureId = null;
          _textureWidth = null;
          _textureHeight = null;
        });
      } on PlatformException catch (error) {
        if (mounted) {
          _reportError(error);
        }
      } finally {
        _textureSyncInFlight = false;
        if (mounted && _textureSyncRequested) {
          _textureSyncRequested = false;
          _scheduleTextureSync();
        }
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _scheduleResizeSync() {
    if (_resizeSyncTimer?.isActive ?? false) return;
    _resizeSyncTimer = Timer(_resizeSyncDelay, () {
      _resizeSyncTimer = null;
      if (mounted) {
        _scheduleTextureSync();
      }
    });
  }

  Future<void> _sendMouseMove(Offset position) {
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    final devicePoint = _toDevicePoint(position);
    return _channel.invokeMethod<void>('notifyMouseMove', devicePoint);
  }

  void _queueMouseMove(Offset position) {
    _pendingMousePosition = position;
    if (!_mouseMoveInFlight) {
      unawaited(_drainMouseMoves());
    }
  }

  Future<void> _drainMouseMoves() async {
    _mouseMoveInFlight = true;
    try {
      while (mounted && _pendingMousePosition != null) {
        final position = _pendingMousePosition!;
        _pendingMousePosition = null;
        await _sendMouseMove(position);
      }
    } finally {
      _mouseMoveInFlight = false;
      if (mounted && _pendingMousePosition != null) {
        unawaited(_drainMouseMoves());
      }
    }
  }

  Future<void> _sendMouseButton(Offset position, int button, bool isDown) {
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    final devicePoint = _toDevicePoint(position);
    return _channel.invokeMethod<void>('notifyMouseButton', [
      devicePoint[0],
      devicePoint[1],
      button,
      isDown,
    ]);
  }

  int _mapMouseButtonsToServoButton(int buttons) {
    if (buttons == kPrimaryButton) {
      return 0;
    }
    if (buttons == kMiddleMouseButton) {
      return 1;
    }
    if (buttons == kSecondaryButton) {
      return 2;
    }
    if (buttons == kBackMouseButton) {
      return 3;
    }
    if (buttons == kForwardMouseButton) {
      return 4;
    }
    return 0;
  }

  Future<void> _sendMouseLeave() {
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    return _channel.invokeMethod<void>('notifyMouseLeaveViewport');
  }

  Future<void> _sendMouseWheel(Offset position, Offset delta) {
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    final devicePoint = _toDevicePoint(position);
    // Servo expects content-motion deltas, opposite to Flutter scroll offsets.
    return _channel.invokeMethod<void>('notifyMouseWheel', [
      devicePoint[0],
      devicePoint[1],
      (-delta.dx * (_devicePixelRatio ?? 1.0)).round(),
      (-delta.dy * (_devicePixelRatio ?? 1.0)).round(),
    ]);
  }

  void _queueMouseWheel(Offset position, Offset delta) {
    _pendingWheelPosition = position;
    _pendingWheelDelta += delta;
    if (!_wheelInFlight) {
      unawaited(_drainMouseWheel());
    }
  }

  Future<void> _drainMouseWheel() async {
    _wheelInFlight = true;
    try {
      while (mounted && _pendingWheelPosition != null) {
        final position = _pendingWheelPosition!;
        final delta = _pendingWheelDelta;
        _pendingWheelPosition = null;
        _pendingWheelDelta = Offset.zero;
        await _sendMouseWheel(position, delta);
      }
    } finally {
      _wheelInFlight = false;
      if (mounted && _pendingWheelPosition != null) {
        unawaited(_drainMouseWheel());
      }
    }
  }

  Future<void> _sendKeyEvent(KeyEvent event) {
    if (!widget.enableInputPlumbing) {
      return Future<void>.value();
    }

    final isDown = event is KeyDownEvent || event is KeyRepeatEvent;
    if (!isDown && event is! KeyUpEvent) {
      return Future<void>.value();
    }

    return _channel.invokeMethod<void>('notifyKeyEvent', [
      event.logicalKey.keyLabel,
      event.character ?? '',
      isDown,
    ]);
  }

  List<int> _toDevicePoint(Offset position) {
    final devicePixelRatio = _devicePixelRatio ?? 1.0;
    return [
      (position.dx * devicePixelRatio).round(),
      (position.dy * devicePixelRatio).round(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final logicalSize = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : size.width,
          constraints.maxHeight.isFinite ? constraints.maxHeight : size.height,
        );
        final sizeChanged =
            _logicalSize != logicalSize ||
            _devicePixelRatio != devicePixelRatio;
        _logicalSize = logicalSize;
        _devicePixelRatio = devicePixelRatio;
        if (_textureId == null) {
          _scheduleTextureSync();
        } else if (sizeChanged) {
          _scheduleResizeSync();
        }

        final child = _textureId == null
            ? widget.fallback
            : ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Texture(textureId: _textureId!),
                    if (!_hasFrame) widget.fallback,
                    if (_hasFrame &&
                        !_loadFailed &&
                        _accessibilityNodes.isNotEmpty)
                      ServoPageSemantics(
                        nodes: _accessibilityNodes,
                        displayScale: devicePixelRatio,
                        onActivate: widget.enableInputPlumbing
                            ? (id) => unawaited(
                                _respondToControl({
                                  'type': 'accessibilityAction',
                                  'id': id,
                                  'action': 'Click',
                                }),
                              )
                            : null,
                      ),
                    if (_tip != null &&
                        _hover != null &&
                        widget.enableInputPlumbing)
                      Positioned(
                        left: _hover!.dx.clamp(
                          0.0,
                          math.max(0.0, logicalSize.width - 288),
                        ),
                        top: (_hover!.dy + 20).clamp(
                          0.0,
                          math.max(0.0, logicalSize.height - 80),
                        ),
                        child: IgnorePointer(
                          child: Material(
                            color: Theme.of(context).colorScheme.inverseSurface,
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              constraints: BoxConstraints(
                                maxWidth: math.min(280, logicalSize.width),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Text(
                                _tip!,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onInverseSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );

        if (!widget.enableInputPlumbing) {
          return child;
        }

        return Focus(
          focusNode: _focusNode,
          onFocusChange: (focused) => unawaited(_sendFocusState(focused)),
          onKeyEvent: (node, event) {
            if (event is KeyUpEvent && _imeKeys.remove(event.physicalKey)) {
              return KeyEventResult.ignored;
            }
            // Let the engine's text input plugin process text and IME preedit.
            // Navigation and shortcuts continue through Servo's keyboard path.
            final modified =
                HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isMetaPressed ||
                HardwareKeyboard.instance.isAltPressed;
            if (_textInput.attached &&
                !modified &&
                (_textInput.composing ||
                    event.character?.isNotEmpty == true ||
                    event.logicalKey.keyLabel.runes.length == 1 ||
                    event.logicalKey == LogicalKeyboardKey.compose ||
                    event.logicalKey == LogicalKeyboardKey.space)) {
              if (event is! KeyUpEvent) _imeKeys.add(event.physicalKey);
              return KeyEventResult.ignored;
            }
            unawaited(_sendKeyEvent(event));
            return KeyEventResult.handled;
          },
          child: MouseRegion(
            cursor: _cursor,
            onHover: (event) {
              _hover = event.localPosition;
              _queueMouseMove(event.localPosition);
            },
            onExit: (_) {
              _hover = null;
              _setTip(null);
              unawaited(_sendMouseLeave());
            },
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                _setTip(null);
                _focusNode.requestFocus();
                unawaited(_sendFocusState(true));
                _activeMouseButton = _mapMouseButtonsToServoButton(
                  event.buttons,
                );
                unawaited(
                  _sendMouseButton(
                    event.localPosition,
                    _activeMouseButton!,
                    true,
                  ),
                );
              },
              onPointerMove: (event) => _queueMouseMove(event.localPosition),
              onPointerUp: (event) {
                unawaited(
                  _sendMouseButton(
                    event.localPosition,
                    _activeMouseButton ?? 0,
                    false,
                  ),
                );
                _activeMouseButton = null;
              },
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  final zoom = widget.onWheelZoom;
                  if (zoom != null &&
                      HardwareKeyboard.instance.isControlPressed &&
                      event.scrollDelta.dy != 0) {
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (_) => zoom(event.scrollDelta.dy < 0 ? 1 : -1),
                    );
                    return;
                  }
                  _queueMouseWheel(event.localPosition, event.scrollDelta);
                }
              },
              child: child,
            ),
          ),
        );
      },
    );
  }
}
