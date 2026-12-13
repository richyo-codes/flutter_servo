import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_servo/flutter_servo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demos.dart';

enum _ViewportMode { desktop, mobile }

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FlutterServo.init();
  final uri = Uri.tryParse(
    Platform.environment['FLUTTER_SERVO_START_URL'] ?? '',
  );
  final initialUrl =
      uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty
      ? uri.toString()
      : null;
  runApp(ServoBrowserApp(initialUrl: initialUrl));
}

class ServoBrowserApp extends StatelessWidget {
  const ServoBrowserApp({super.key, this.initialUrl});

  final String? initialUrl;

  @override
  Widget build(BuildContext context) {
    const chrome = Color(0xFF11161C);
    return MaterialApp(
      title: 'Servo Browser',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE57345),
          brightness: Brightness.dark,
          surface: chrome,
        ),
        scaffoldBackgroundColor: chrome,
        useMaterial3: true,
      ),
      home: BrowserPage(initialUrl: initialUrl),
    );
  }
}

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.initialUrl});

  final String? initialUrl;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final _surfaceController = FlutterServoController();
  final _tabs = <int>[0];
  int _currentTab = 0;
  int _nextTab = 1;
  bool _switching = false;
  final _addresses = <int, String>{};
  final _titles = <int, String>{};
  final _tabScroll = ScrollController();
  int? _switchTarget;

  String _labelFor(int id) {
    final title = _titles[id];
    if (title != null) return title;
    final address = _addresses[id] ?? (id == 0 ? widget.initialUrl : null);
    if (address == null || address == 'about:blank') return 'New tab';
    if (address.startsWith('demo:')) return address.substring(5);
    if (address.startsWith('data:') || address.startsWith('<')) {
      return 'Local page';
    }
    final host = Uri.tryParse(address)?.host ?? '';
    return host.isEmpty ? 'New tab' : host.replaceFirst(RegExp(r'^www\.'), '');
  }

  void _handleTitle(String? title) {
    final id = _switchTarget ?? _currentTab;
    final text = title?.trim() ?? '';
    setState(() {
      if (text.isEmpty) {
        _titles.remove(id);
      } else {
        _titles[id] = text;
      }
    });
  }

  final _closedTabs = <String>[];

  void _closeTab() {
    if (_tabs.length == 1) return;
    final index = _tabs.indexOf(_currentTab);
    _selectTab(_tabs[index == 0 ? 1 : index - 1], close: true);
  }

  void _cycleTab(int delta) {
    _selectTab(_tabs[(_tabs.indexOf(_currentTab) + delta) % _tabs.length]);
  }

  void _moveTab(int delta) {
    final from = _tabs.indexOf(_currentTab);
    final to = from + delta;
    if (_switching || to < 0 || to >= _tabs.length) return;
    setState(() => _tabs.insert(to, _tabs.removeAt(from)));
    _revealTab();
  }

  void _revealTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tabScroll.hasClients) return;
      final position = _tabScroll.position;
      if (position.maxScrollExtent == 0) return;
      final viewport = position.viewportDimension;
      final width = (position.maxScrollExtent + viewport) / _tabs.length;
      final left = width * _tabs.indexOf(_currentTab);
      final target = width >= viewport
          ? left
          : position.pixels.clamp(left + width - viewport, left);
      _tabScroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
  }

  Future<void> _selectTab(
    int id, {
    bool close = false,
    bool reopen = false,
  }) async {
    if (_switching || !_surfaceController.isAttached || id == _currentTab) {
      return;
    }
    _switching = true;
    _switchTarget = id;
    final old = _currentTab;
    _demoLoadGeneration++;
    if (_addressFocusNode.hasFocus) _browserFocusNode.requestFocus();
    try {
      final accepted = await _surfaceController.selectTab(
        id,
        closePrevious: close,
      );
      if (!mounted) return;
      if (!accepted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Tab switching requires an active Servo renderer with tab support.',
            ),
          ),
        );
        return;
      }
      final adding = !_tabs.contains(id);
      setState(() {
        if (adding) _tabs.add(id);
        if (close) {
          _tabs.remove(old);
          final address = _addresses.remove(old) ?? 'about:blank';
          if (address == 'about:blank' ||
              address.startsWith('demo:') ||
              {'http', 'https'}.contains(Uri.tryParse(address)?.scheme)) {
            _closedTabs.add(address);
            if (_closedTabs.length > 20) _closedTabs.removeAt(0);
          }
          _titles.remove(old);
        }
        _currentTab = id;
        _surfaceError = null;
        _addressController.text = _addresses[id] ?? 'about:blank';
      });
      _revealTab();
      if (reopen && _closedTabs.last != 'about:blank') {
        _loadQuickSite(_closedTabs.removeLast());
      } else if (adding) {
        if (reopen) _closedTabs.removeLast();
        _focusAddressBar();
      }
    } finally {
      _switchTarget = null;
      _switching = false;
    }
  }

  static const _bookmarksKey = 'browser.bookmarks';

  late final TextEditingController _addressController = TextEditingController(
    text: _content,
  );
  final FocusNode _addressFocusNode = FocusNode();
  final FocusNode _browserFocusNode = FocusNode();
  final Set<PhysicalKeyboardKey> _handledShortcutKeys = {};

  late String _content = widget.initialUrl ?? FlutterServo.mvpInitialUrl();
  FlutterServoContentType _contentType = FlutterServoContentType.url;
  int _reloadRevision = 0;
  int _zoomPercent = 100;
  bool _isLoading = false;
  PlatformException? _surfaceError;
  FlutterServoLoadProgress _loadProgress = FlutterServoLoadProgress.complete;
  bool _canGoBack = false;
  bool _canGoForward = false;
  _ViewportMode _viewportMode = _ViewportMode.desktop;
  List<String> _bookmarks = const [];
  late final Future<void> _bookmarksReady;
  bool _bookmarkUpdateInFlight = false;
  int _demoLoadGeneration = 0;
  final Map<String, BrowserDemo> _demoDocuments = {};

  @override
  void initState() {
    super.initState();
    _addresses[_currentTab] = _content;
    FocusManager.instance.addEarlyKeyEventHandler(_handleBrowserKeyEvent);
    _bookmarksReady = _loadBookmarks();
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleBrowserKeyEvent);
    _browserFocusNode.dispose();
    _tabScroll.dispose();
    _addressController.dispose();
    _addressFocusNode.dispose();
    super.dispose();
  }

  bool get _isHtmlInput {
    final input = _addressController.text.trimLeft().toLowerCase();
    return input.startsWith('<') || input.contains('<html');
  }

  String? get _bookmarkableAddress {
    final uri = Uri.tryParse(_addressController.text.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    return uri.toString();
  }

  Future<void> _loadBookmarks() async {
    final preferences = await SharedPreferences.getInstance();
    final bookmarks = preferences.getStringList(_bookmarksKey) ?? const [];
    if (mounted) {
      setState(() => _bookmarks = bookmarks);
    }
  }

  Future<void> _toggleBookmark() async {
    final address = _bookmarkableAddress;
    if (address == null || _bookmarkUpdateInFlight) {
      return;
    }
    setState(() => _bookmarkUpdateInFlight = true);
    try {
      await _bookmarksReady;
      final bookmarks = [..._bookmarks];
      if (!bookmarks.remove(address)) {
        bookmarks.add(address);
        bookmarks.sort();
      }
      final preferences = await SharedPreferences.getInstance();
      final saved = await preferences.setStringList(_bookmarksKey, bookmarks);
      if (saved && mounted) {
        setState(() => _bookmarks = bookmarks);
      }
    } finally {
      if (mounted) {
        setState(() => _bookmarkUpdateInFlight = false);
      }
    }
  }

  void _focusAddressBar() {
    _addressFocusNode.requestFocus();
    _addressController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _addressController.text.length,
    );
  }

  bool get _supportsZoom =>
      resolveFlutterServoBackend(FlutterServoBackend.auto) ==
      FlutterServoBackend.servo;

  void _setZoom(int percent) {
    setState(() => _zoomPercent = percent.clamp(50, 300));
  }

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
  ];

  SingleActivator _ctrl(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(key, control: true, shift: shift, includeRepeats: false);

  Map<ShortcutActivator, VoidCallback> get _browserShortcuts => {
    if (Platform.isLinux || Platform.isWindows) ...{
      _ctrl(LogicalKeyboardKey.keyT): () => _selectTab(_nextTab++),
      _ctrl(LogicalKeyboardKey.keyT, shift: true): () {
        if (_closedTabs.isNotEmpty) _selectTab(_nextTab++, reopen: true);
      },
      _ctrl(LogicalKeyboardKey.keyW): _closeTab,
      _ctrl(LogicalKeyboardKey.f4): _closeTab,
      _ctrl(LogicalKeyboardKey.tab): () => _cycleTab(1),
      _ctrl(LogicalKeyboardKey.tab, shift: true): () => _cycleTab(-1),
      _ctrl(LogicalKeyboardKey.pageDown): () => _cycleTab(1),
      _ctrl(LogicalKeyboardKey.pageUp): () => _cycleTab(-1),
      _ctrl(LogicalKeyboardKey.pageDown, shift: true): () => _moveTab(1),
      _ctrl(LogicalKeyboardKey.pageUp, shift: true): () => _moveTab(-1),
      for (var i = 0; i < _digits.length; i++)
        _ctrl(_digits[i]): () {
          if (i < _tabs.length) _selectTab(_tabs[i]);
        },
      _ctrl(LogicalKeyboardKey.digit9): () => _selectTab(_tabs.last),
    },
    const SingleActivator(LogicalKeyboardKey.keyL, control: true):
        _focusAddressBar,
    const SingleActivator(LogicalKeyboardKey.keyK, control: true):
        _focusAddressBar,
    const SingleActivator(LogicalKeyboardKey.keyD, alt: true): _focusAddressBar,
    const SingleActivator(LogicalKeyboardKey.f6): _focusAddressBar,
    if (_supportsZoom) ...{
      const SingleActivator(LogicalKeyboardKey.equal, control: true): () =>
          _setZoom(_zoomPercent + 10),
      const SingleActivator(
        LogicalKeyboardKey.equal,
        control: true,
        shift: true,
      ): () =>
          _setZoom(_zoomPercent + 10),
      const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true): () =>
          _setZoom(_zoomPercent + 10),
      const SingleActivator(LogicalKeyboardKey.minus, control: true): () =>
          _setZoom(_zoomPercent - 10),
      const SingleActivator(
        LogicalKeyboardKey.numpadSubtract,
        control: true,
      ): () =>
          _setZoom(_zoomPercent - 10),
      const SingleActivator(LogicalKeyboardKey.digit0, control: true): () =>
          _setZoom(100),
    },
    const SingleActivator(
      LogicalKeyboardKey.keyR,
      control: true,
      includeRepeats: false,
    ): () {
      _reload();
    },
    const SingleActivator(LogicalKeyboardKey.f5, includeRepeats: false): () {
      _reload();
    },
    const SingleActivator(
      LogicalKeyboardKey.arrowLeft,
      alt: true,
      includeRepeats: false,
    ): () {
      _goBack();
    },
    const SingleActivator(
      LogicalKeyboardKey.arrowRight,
      alt: true,
      includeRepeats: false,
    ): () {
      _goForward();
    },
    const SingleActivator(
      LogicalKeyboardKey.keyD,
      control: true,
      includeRepeats: false,
    ): () {
      _toggleBookmark();
    },
  };

  KeyEventResult _handleBrowserKeyEvent(KeyEvent event) {
    if (!mounted || !_browserFocusNode.hasFocus) return KeyEventResult.ignored;
    if (event is KeyUpEvent && _handledShortcutKeys.remove(event.physicalKey)) {
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent &&
        _handledShortcutKeys.contains(event.physicalKey)) {
      return KeyEventResult.handled;
    }
    // Browser commands take precedence over the focused webpage's input handler.
    for (final shortcut in _browserShortcuts.entries) {
      if (shortcut.key.accepts(event, HardwareKeyboard.instance)) {
        _handledShortcutKeys.add(event.physicalKey);
        shortcut.value();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _navigate() {
    final rawInput = _addressController.text.trim();
    if (rawInput.isEmpty) {
      return;
    }
    for (final demo in BrowserDemo.values) {
      if (rawInput == 'demo:${demo.id}') {
        _openDemo(demo);
        return;
      }
    }
    if (Uri.tryParse(rawInput)?.scheme == 'demo') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unknown demo. Choose one from Embedding demos.'),
        ),
      );
      return;
    }
    _demoLoadGeneration++;

    final contentType = _isHtmlInput
        ? FlutterServoContentType.html
        : FlutterServoContentType.url;
    final target = contentType == FlutterServoContentType.html
        ? rawInput
        : _resolveAddress(rawInput);
    _addressFocusNode.unfocus();
    setState(() {
      _content = target;
      _titles.remove(_currentTab);
      _addresses[_currentTab] = target;
      _surfaceError = null;
      _contentType = contentType;
      _isLoading = true;
      _loadProgress = FlutterServoLoadProgress.started;
      _reloadRevision++;
    });
  }

  String _resolveAddress(String input) {
    final uri = Uri.tryParse(input);
    if (uri != null && uri.hasScheme) {
      return input;
    }
    if (input.contains(RegExp(r'\s'))) {
      return 'https://duckduckgo.com/html/?q=${Uri.encodeQueryComponent(input)}';
    }
    return 'https://$input';
  }

  void _beginLoading() {
    setState(() {
      _surfaceError = null;
      _isLoading = true;
      _loadProgress = FlutterServoLoadProgress.started;
    });
  }

  Future<void> _goBack() async {
    if (!await _surfaceController.goBack()) {
      return;
    }
    if (mounted) {
      _beginLoading();
    }
  }

  Future<void> _goForward() async {
    if (!await _surfaceController.goForward()) {
      return;
    }
    if (mounted) {
      _beginLoading();
    }
  }

  Future<void> _reload() async {
    if (_surfaceError != null) {
      setState(() {
        _surfaceError = null;
        _reloadRevision++;
        _isLoading = true;
        _loadProgress = FlutterServoLoadProgress.started;
      });
      return;
    }
    if (!await _surfaceController.reload()) {
      return;
    }
    if (mounted) {
      _beginLoading();
    }
  }

  void _loadQuickSite(String url) {
    _addressController.text = url;
    _navigate();
  }

  Future<void> _openDemo(BrowserDemo demo) async {
    final generation = ++_demoLoadGeneration;
    try {
      final html = await rootBundle.loadString(demo.asset);
      if (!mounted || generation != _demoLoadGeneration) return;
      _addressFocusNode.unfocus();
      setState(() {
        // FlutterServoSurface trims content before sending it to the renderer.
        _demoDocuments[html.trim()] = demo;
        _content = html;
        _contentType = FlutterServoContentType.html;
        _addressController.text = 'demo:${demo.id}';
        _addresses[_currentTab] = _addressController.text;
        _titles[_currentTab] = demo.label;
        _reloadRevision++;
        _surfaceError = null;
        _isLoading = true;
        _loadProgress = FlutterServoLoadProgress.started;
        _canGoBack = false;
        _canGoForward = false;
      });
    } catch (error) {
      if (!mounted || generation != _demoLoadGeneration) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open demo: $error')));
    }
  }

  void _setViewportMode(_ViewportMode mode) {
    if (_viewportMode == mode) {
      return;
    }
    setState(() {
      _viewportMode = mode;
      _isLoading = true;
      _loadProgress = FlutterServoLoadProgress.started;
      _reloadRevision++;
    });
  }

  void _handleNavigationState(FlutterServoNavigationState state) {
    if (!mounted) {
      return;
    }
    setState(() {
      if (state.url.isNotEmpty) {
        final address = _displayAddress(state.url);
        _addresses[_switchTarget ?? _currentTab] = address;
        if (!_addressFocusNode.hasFocus) _addressController.text = address;
      }
      _canGoBack = state.canGoBack;
      _canGoForward = state.canGoForward;
    });
  }

  String _displayAddress(String url) {
    if (url.startsWith('data:')) {
      try {
        // Match document content, not merely the scheme: unrelated data URLs
        // must not acquire a trusted demo label, including during history moves.
        // UriData treats a literal '#' as payload; Servo uses it as a fragment.
        // Encoded %23 characters inside the document must remain untouched.
        final uri = Uri.parse(url.split('#').first);
        final demo = _demoDocuments[uri.data?.contentAsString()];
        if (demo != null) return 'demo:${demo.id}';
      } on FormatException {
        // Preserve malformed or non-text URLs as supplied by the renderer.
      }
    }
    return url;
  }

  void _handleLoadProgress(FlutterServoLoadProgress progress) {
    if (!mounted) {
      return;
    }
    setState(() {
      _loadProgress = progress;
      _isLoading =
          progress == FlutterServoLoadProgress.started ||
          progress == FlutterServoLoadProgress.firstFrame;
    });
  }

  void _handleSurfaceError(PlatformException error) {
    if (!mounted) return;
    setState(() {
      _surfaceError = error;
      _isLoading = false;
      _loadProgress = FlutterServoLoadProgress.failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: _browserShortcuts,
      child: Focus(
        focusNode: _browserFocusNode,
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                if (Platform.isLinux || Platform.isWindows)
                  _TabStrip(
                    tabs: _tabs,
                    current: _currentTab,
                    scroll: _tabScroll,
                    labelFor: _labelFor,
                    loading: _isLoading,
                    onSelect: _selectTab,
                    onAdd: () => _selectTab(_nextTab++),
                    onClose: _closeTab,
                    onMove: (from, to) => setState(() {
                      _tabs.insert(to, _tabs.removeAt(from));
                    }),
                  )
                else
                  _BrowserIdentity(isLoading: _isLoading),
                _BrowserToolbar(
                  addressController: _addressController,
                  addressFocusNode: _addressFocusNode,
                  canGoBack: _canGoBack,
                  canGoForward: _canGoForward,
                  isLoading: _isLoading,
                  bookmarks: _bookmarks,
                  currentBookmark: _bookmarkableAddress,
                  bookmarkUpdateInFlight: _bookmarkUpdateInFlight,
                  viewportMode: _viewportMode,
                  onBack: _goBack,
                  onForward: _goForward,
                  onReload: _reload,
                  onToggleBookmark: _toggleBookmark,
                  onOpenBookmark: _loadQuickSite,
                  onOpenDemo: _openDemo,
                  onSubmit: _navigate,
                  onViewportModeChanged: _setViewportMode,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: _BrowserViewport(
                      controller: _surfaceController,
                      content: _content,
                      contentType: _contentType,
                      reloadRevision: _reloadRevision,
                      pageZoom: _zoomPercent / 100,
                      onWheelZoom: _supportsZoom
                          ? (steps) => _setZoom(_zoomPercent + 10 * steps)
                          : null,
                      loadProgress: _loadProgress,
                      viewportMode: _viewportMode,
                      onLoadProgressChanged: _handleLoadProgress,
                      onNavigationStateChanged: _handleNavigationState,
                      onTitleChanged: _handleTitle,
                      onQuickSite: _loadQuickSite,
                      error: _surfaceError,
                      onError: _handleSurfaceError,
                      onRetry: _reload,
                    ),
                  ),
                ),
                _BrowserStatus(
                  isLoading: _isLoading,
                  viewportMode: _viewportMode,
                  currentAddress: _addressController.text,
                  zoomPercent: _zoomPercent,
                  onResetZoom: _supportsZoom ? () => _setZoom(100) : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.tabs,
    required this.current,
    required this.scroll,
    required this.labelFor,
    required this.loading,
    required this.onSelect,
    required this.onAdd,
    required this.onClose,
    required this.onMove,
  });

  final List<int> tabs;
  final int current;
  final ScrollController scroll;
  final String Function(int) labelFor;
  final bool loading;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;
  final VoidCallback onClose;
  final ReorderCallback onMove;

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFFE57345);
    const muted = Color(0xFFA2AFBE);
    return Container(
      height: 44,
      color: const Color(0xFF0C1117),
      padding: const EdgeInsets.fromLTRB(8, 6, 6, 0),
      child: Row(
        children: [
          Flexible(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final width = (bounds.maxWidth / tabs.length).clamp(
                  132.0,
                  218.0,
                );
                return ReorderableListView.builder(
                  scrollController: scroll,
                  scrollDirection: Axis.horizontal,
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  itemExtent: width,
                  itemCount: tabs.length,
                  onReorderItem: onMove,
                  itemBuilder: (context, index) {
                    final id = tabs[index];
                    final selected = id == current;
                    final title = labelFor(id);
                    return Semantics(
                      key: ValueKey('tab-$id'),
                      selected: selected,
                      child: Material(
                        color: selected
                            ? const Color(0xFF171D24)
                            : Colors.transparent,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(10),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Row(
                          children: [
                            Expanded(
                              child: ReorderableDragStartListener(
                                key: ValueKey('tab-drag-$id'),
                                index: index,
                                enabled: tabs.length > 1,
                                child: InkWell(
                                  onTap: () => onSelect(id),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: Row(
                                      children: [
                                        if (selected && loading)
                                          const SizedBox.square(
                                            dimension: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.6,
                                              color: accent,
                                              semanticsLabel: 'Loading page',
                                            ),
                                          )
                                        else
                                          Icon(
                                            Icons.language,
                                            size: 16,
                                            color: selected ? accent : muted,
                                          ),
                                        const SizedBox(width: 9),
                                        Expanded(
                                          child: Tooltip(
                                            message: title,
                                            child: Text(
                                              title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: selected
                                                    ? Colors.white
                                                    : muted,
                                                fontWeight: selected
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (selected && tabs.length > 1)
                              IconButton(
                                tooltip: 'Close tab',
                                onPressed: onClose,
                                iconSize: 16,
                                color: muted,
                                icon: const Icon(Icons.close_rounded),
                              )
                            else if (!selected &&
                                index + 1 < tabs.length &&
                                tabs[index + 1] != current)
                              const VerticalDivider(
                                width: 1,
                                indent: 10,
                                endIndent: 10,
                                color: Color(0xFF303945),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'New tab',
            iconSize: 20,
            color: muted,
            icon: const Icon(Icons.add_rounded),
            onPressed: onAdd,
          ),
        ],
      ),
    );
  }
}

class _BrowserIdentity extends StatelessWidget {
  const _BrowserIdentity({required this.isLoading});

  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFF29313A))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: const BoxDecoration(
                color: Color(0xFFE57345),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 9),
            Text(
              resolveFlutterServoBackend(FlutterServoBackend.auto) ==
                      FlutterServoBackend.webview
                  ? 'WEBVIEW'
                  : 'SERVO',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: 1.8,
              ),
            ),
            if (constraints.maxWidth >= 350) ...[
              const SizedBox(width: 10),
              const Text(
                'Browser MVP',
                style: TextStyle(color: Color(0xFF9BA8B5)),
              ),
            ],
            const Spacer(),
            _StatePill(
              label: isLoading ? 'LOADING' : 'READY',
              active: isLoading,
            ),
          ],
        ),
      ),
    );
  }
}

class _BrowserToolbar extends StatelessWidget {
  const _BrowserToolbar({
    required this.addressController,
    required this.addressFocusNode,
    required this.canGoBack,
    required this.canGoForward,
    required this.isLoading,
    required this.bookmarks,
    required this.currentBookmark,
    required this.bookmarkUpdateInFlight,
    required this.viewportMode,
    required this.onBack,
    required this.onForward,
    required this.onReload,
    required this.onToggleBookmark,
    required this.onOpenBookmark,
    required this.onOpenDemo,
    required this.onSubmit,
    required this.onViewportModeChanged,
  });

  final TextEditingController addressController;
  final FocusNode addressFocusNode;
  final bool canGoBack;
  final bool canGoForward;
  final bool isLoading;
  final List<String> bookmarks;
  final String? currentBookmark;
  final bool bookmarkUpdateInFlight;
  final _ViewportMode viewportMode;
  final Future<void> Function() onBack;
  final Future<void> Function() onForward;
  final Future<void> Function() onReload;
  final Future<void> Function() onToggleBookmark;
  final ValueChanged<String> onOpenBookmark;
  final ValueChanged<BrowserDemo> onOpenDemo;
  final VoidCallback onSubmit;
  final ValueChanged<_ViewportMode> onViewportModeChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF171D24),
        border: Border(bottom: BorderSide(color: Color(0xFF29313A))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 720;
          final navigation = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Back',
                onPressed: canGoBack && !isLoading ? () => onBack() : null,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              IconButton(
                tooltip: 'Forward',
                onPressed: canGoForward && !isLoading
                    ? () => onForward()
                    : null,
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
              IconButton(
                tooltip: 'Reload',
                onPressed: isLoading ? null : () => onReload(),
                icon: isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
              ),
            ],
          );
          final address = TextField(
            controller: addressController,
            focusNode: addressFocusNode,
            onSubmitted: (_) => onSubmit(),
            textInputAction: TextInputAction.go,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.travel_explore_outlined, size: 19),
              suffixIcon: IconButton(
                tooltip: 'Open address',
                onPressed: onSubmit,
                icon: const Icon(Icons.arrow_upward_rounded, size: 19),
              ),
              hintText: 'Search or enter an address',
              filled: true,
              fillColor: const Color(0xFF0E1319),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF34404C)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFF34404C)),
              ),
            ),
            style: theme.textTheme.bodyMedium,
          );
          final mode = SegmentedButton<_ViewportMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: _ViewportMode.desktop,
                icon: Icon(Icons.desktop_windows_outlined, size: 17),
                tooltip: 'Desktop viewport',
              ),
              ButtonSegment(
                value: _ViewportMode.mobile,
                icon: Icon(Icons.phone_android_outlined, size: 17),
                tooltip: 'Mobile viewport',
              ),
            ],
            selected: {viewportMode},
            onSelectionChanged: (selection) =>
                onViewportModeChanged(selection.single),
          );
          final bookmarkControls = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<BrowserDemo>(
                key: const ValueKey('demos-menu'),
                tooltip: 'Embedding demos',
                onSelected: onOpenDemo,
                itemBuilder: (context) => [
                  for (final demo in BrowserDemo.values)
                    PopupMenuItem(value: demo, child: Text(demo.label)),
                ],
                icon: const Icon(Icons.science_outlined),
              ),
              IconButton(
                key: const ValueKey('bookmark-toggle'),
                tooltip:
                    currentBookmark != null &&
                        bookmarks.contains(currentBookmark)
                    ? 'Remove bookmark'
                    : 'Bookmark page',
                onPressed: currentBookmark == null || bookmarkUpdateInFlight
                    ? null
                    : () => onToggleBookmark(),
                icon: Icon(
                  currentBookmark != null && bookmarks.contains(currentBookmark)
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                ),
              ),
              PopupMenuButton<String>(
                key: const ValueKey('bookmarks-menu'),
                tooltip: 'Bookmarks',
                enabled: bookmarks.isNotEmpty,
                onSelected: onOpenBookmark,
                itemBuilder: (context) => [
                  for (final bookmark in bookmarks)
                    PopupMenuItem(value: bookmark, child: Text(bookmark)),
                ],
                icon: const Icon(Icons.bookmarks_outlined),
              ),
            ],
          );

          if (compact) {
            return Column(
              children: [
                Row(children: [navigation, const Spacer(), bookmarkControls]),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: address),
                    const SizedBox(width: 8),
                    mode,
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              navigation,
              const SizedBox(width: 8),
              Expanded(child: address),
              const SizedBox(width: 10),
              bookmarkControls,
              const SizedBox(width: 6),
              mode,
            ],
          );
        },
      ),
    );
  }
}

class _BrowserViewport extends StatelessWidget {
  const _BrowserViewport({
    required this.controller,
    required this.content,
    required this.contentType,
    required this.reloadRevision,
    required this.pageZoom,
    required this.onWheelZoom,
    required this.loadProgress,
    required this.viewportMode,
    required this.onLoadProgressChanged,
    required this.onNavigationStateChanged,
    required this.onTitleChanged,
    required this.onQuickSite,
    required this.error,
    required this.onError,
    required this.onRetry,
  });

  final FlutterServoController controller;
  final String content;
  final FlutterServoContentType contentType;
  final int reloadRevision;
  final double pageZoom;
  final ValueChanged<int>? onWheelZoom;
  final FlutterServoLoadProgress loadProgress;
  final _ViewportMode viewportMode;
  final ValueChanged<FlutterServoLoadProgress> onLoadProgressChanged;
  final ValueChanged<FlutterServoNavigationState> onNavigationStateChanged;
  final ValueChanged<String?> onTitleChanged;
  final ValueChanged<String> onQuickSite;
  final PlatformException? error;
  final ValueChanged<PlatformException> onError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final fallback = _PageLoadingSurface(content: content);
    final surface = contentType == FlutterServoContentType.html
        ? FlutterServoSurface.html(
            controller: controller,
            content: content,
            fallback: fallback,
            reloadRevision: reloadRevision,
            pageZoom: pageZoom,
            onWheelZoom: onWheelZoom,
            onLoadProgressChanged: onLoadProgressChanged,
            onNavigationStateChanged: onNavigationStateChanged,
            onTitleChanged: onTitleChanged,
            onError: onError,
            enableContextMenu: true,
          )
        : FlutterServoSurface.url(
            controller: controller,
            content: content,
            fallback: fallback,
            reloadRevision: reloadRevision,
            pageZoom: pageZoom,
            onWheelZoom: onWheelZoom,
            onLoadProgressChanged: onLoadProgressChanged,
            onNavigationStateChanged: onNavigationStateChanged,
            onTitleChanged: onTitleChanged,
            onError: onError,
            enableContextMenu: true,
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF0C1117),
        border: Border.all(color: const Color(0xFF29313A)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = viewportMode == _ViewportMode.mobile
                    ? constraints.maxWidth.clamp(1.0, 390.0)
                    : constraints.maxWidth;
                return Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: width,
                    height: constraints.maxHeight,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(15),
                      child: surface,
                    ),
                  ),
                );
              },
            ),
          ),
          if (error != null)
            Positioned.fill(
              child: ColoredBox(
                color: const Color(0xFF10171E),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Page could not be rendered',
                          style: Theme.of(context).textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          error!.message ??
                              'The native renderer reported an error.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 20),
                        FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Try Again'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (error == null &&
              (loadProgress == FlutterServoLoadProgress.started ||
                  loadProgress == FlutterServoLoadProgress.firstFrame))
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }
}

class _PageLoadingSurface extends StatelessWidget {
  const _PageLoadingSurface({required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(content)?.host ?? '';
    return ColoredBox(
      color: const Color(0xFF10171E),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.language, size: 28, color: Color(0xFF93A1AD)),
              const SizedBox(height: 18),
              Text(
                host.isEmpty ? 'Opening page' : 'Opening $host',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrowserStatus extends StatelessWidget {
  const _BrowserStatus({
    required this.isLoading,
    required this.viewportMode,
    required this.currentAddress,
    required this.zoomPercent,
    required this.onResetZoom,
  });

  final bool isLoading;
  final _ViewportMode viewportMode;
  final String currentAddress;
  final int zoomPercent;
  final VoidCallback? onResetZoom;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(currentAddress)?.host;
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF171D24),
        border: Border(top: BorderSide(color: Color(0xFF29313A))),
      ),
      child: Row(
        children: [
          Icon(
            isLoading ? Icons.sync : Icons.language,
            size: 14,
            color: isLoading
                ? const Color(0xFFE9B44C)
                : const Color(0xFF77C6A2),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              isLoading
                  ? 'Loading page'
                  : (host?.isNotEmpty ?? false)
                  ? host!
                  : 'Local document',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF9BA8B5)),
            ),
          ),
          if (onResetZoom != null)
            TextButton(
              onPressed: onResetZoom,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 26),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text('$zoomPercent%', semanticsLabel: 'Reset page zoom'),
            ),
          Text(
            viewportMode == _ViewportMode.mobile ? '390px MOBILE' : 'DESKTOP',
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
              color: Color(0xFF9BA8B5),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatePill extends StatelessWidget {
  const _StatePill({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: active ? const Color(0xFF473A28) : const Color(0xFF202A33),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: active ? const Color(0xFFEFD094) : const Color(0xFFB5C1CB),
          ),
        ),
      ),
    );
  }
}
