import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart' show kPrimaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_servo/flutter_servo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'browser_sidebar.dart';
import 'demos.dart';
import 'dev_console.dart';

enum _ViewportMode { desktop, mobile }

enum _TabAction { create, duplicate, copyAddress, close }

// Servo sends bare extensions. Don't forward arbitrary page-provided globs
// or Windows filter delimiters to the OS picker.
List<String>? uploadExtensions(List<String> filters) {
  final valid = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._+-]{0,31}$');
  if (filters.isEmpty ||
      filters.length > 64 ||
      !filters.every(valid.hasMatch)) {
    return null;
  }
  return {
    for (final ext in filters) ...[ext.toLowerCase(), ext.toUpperCase()],
  }.toList();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const androidServo = bool.fromEnvironment('FLUTTER_SERVO_ANDROID');
  await FlutterServo.init(
    backend: Platform.isAndroid && androidServo
        ? FlutterServoBackend.androidServo
        : FlutterServoBackend.auto,
  );
  final uri = Uri.tryParse(
    Platform.environment['FLUTTER_SERVO_START_URL'] ?? '',
  );
  final initialUrl =
      uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty
      ? uri.toString()
      : Platform.isAndroid && androidServo
      ? 'https://example.com'
      : null;
  runApp(
    ServoBrowserApp(initialUrl: initialUrl, deferChrome: Platform.isWindows),
  );
}

class ServoBrowserApp extends StatelessWidget {
  const ServoBrowserApp({super.key, this.initialUrl, this.deferChrome = false});

  final String? initialUrl;
  final bool deferChrome;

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
        popupMenuTheme: PopupMenuThemeData(
          color: const Color(0xFF171D24),
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.black87,
          elevation: 6,
          menuPadding: const EdgeInsets.symmetric(vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: const BorderSide(color: Color(0xFF34404C)),
          ),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 13,
              color: states.contains(WidgetState.disabled)
                  ? const Color(0xFF788694)
                  : const Color(0xFFE5ECF3),
            ),
          ),
        ),
        useMaterial3: true,
      ),
      home: BrowserPage(initialUrl: initialUrl, deferChrome: deferChrome),
    );
  }
}

class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.initialUrl, this.deferChrome = false});

  final String? initialUrl;
  final bool deferChrome;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final _surfaceController = FlutterServoController();
  final _consoles = <int, ConsoleLog>{};
  bool _consoleOpen = false;

  void _toggleConsole() {
    setState(() => _consoleOpen = !_consoleOpen);
    if (!_consoleOpen) _surfaceController.requestFocus();
  }

  void _log(int tab, String level, String text) {
    if (!_tabs.contains(tab) && tab != _switchTarget) return;
    (_consoles[tab] ??= ConsoleLog()).add(level, text);
  }

  final _tabs = <int>[0];
  int _currentTab = 0;
  int _nextTab = 1;
  bool _switching = false;
  final _addresses = <int, String>{};
  final _titles = <int, String>{};
  final _icons = <int, Uint8List>{};
  final _drafts = <int, String>{};
  final _zooms = <int, int>{};
  String? _statusText;
  bool _pickingFiles = false;

  Future<List<Uri>> _pickUploadFiles(
    List<String> filters,
    bool multiple,
  ) async {
    if (_pickingFiles || _switching) return const [];
    _pickingFiles = true;
    final tab = _currentTab;
    try {
      final extensions = uploadExtensions(filters);
      final type = extensions == null ? FileType.any : FileType.custom;
      final files = multiple
          ? await FilePicker.pickFiles(
              dialogTitle: 'Choose files to share with this page',
              type: type,
              allowedExtensions: extensions,
            )
          : [
              ?await FilePicker.pickFile(
                dialogTitle: 'Choose a file to share with this page',
                type: type,
                allowedExtensions: extensions,
              ),
            ];
      if (!mounted || _switching || _currentTab != tab) return const [];
      if (files.length > 64) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select up to 64 files at a time.')),
        );
        return const [];
      }
      return [for (final file in files) file.uri];
    } on Exception {
      if (mounted && _currentTab == tab) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the system file picker.'),
          ),
        );
      }
      return const [];
    } finally {
      _pickingFiles = false;
    }
  }

  ({String url, Stopwatch age})? _clickedLink;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _popupNotice;

  void _rememberLink(PointerDownEvent event) {
    _clickedLink = null;
    if (event.buttons != kPrimaryMouseButton || _switching) return;
    final uri = Uri.tryParse(_statusText ?? '');
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return;
    }
    _clickedLink = (url: uri.toString(), age: Stopwatch()..start());
  }

  void _clearPopup() {
    _clickedLink = null;
    _popupNotice?.close();
    _popupNotice = null;
  }

  void _popupBlocked() {
    if (!mounted || _switching) return;
    // Servo reports no popup URL. Offer only the visible link as a separate
    // navigation, never as authorization for the blocked window.
    final click = _clickedLink;
    _clickedLink = null;
    final url = click != null && click.age.elapsed < const Duration(seconds: 2)
        ? click.url
        : null;
    if (_popupNotice != null && url == null) return;
    _clearPopup();
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> notice;
    notice = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          url == null
              ? 'Popup blocked.'
              : 'Popup blocked. Link under pointer: $url',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        showCloseIcon: true,
        action: url == null
            ? null
            : SnackBarAction(
                label: 'Open link in new tab',
                onPressed: () {
                  if (mounted && !_switching && _popupNotice == notice) {
                    _popupNotice = null;
                    _selectTab(_nextTab++, initialAddress: url);
                  }
                },
              ),
      ),
    );
    _popupNotice = notice;
    notice.closed.then((_) {
      if (_popupNotice == notice) _popupNotice = null;
    });
  }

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

  void _handleIcon(Uint8List? icon) {
    final id = _switchTarget ?? _currentTab;
    setState(() {
      if (icon == null) {
        _icons.remove(id);
      } else {
        _icons[id] = icon;
      }
    });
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

  bool _canRestore(String address) =>
      address == 'about:blank' ||
      address.startsWith('demo:') ||
      {'http', 'https'}.contains(Uri.tryParse(address)?.scheme);

  void _forgetTab(int id) {
    _consoles.remove(id)?.dispose();
    _tabs.remove(id);
    final address = _addresses.remove(id) ?? 'about:blank';
    if (_canRestore(address)) {
      _closedTabs.add(address);
      if (_closedTabs.length > 20) _closedTabs.removeAt(0);
    }
    _titles.remove(id);
    _icons.remove(id);
    _drafts.remove(id);
    _zooms.remove(id);
  }

  Future<void> _showTabMenu(int id, Offset globalPosition) async {
    if (_switching) return;
    final address = _addresses[id] ?? 'about:blank';
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final position = overlay.globalToLocal(globalPosition);
    PopupMenuItem<_TabAction> item(
      _TabAction action,
      IconData icon,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem(
      value: action,
      enabled: enabled,
      height: 34,
      child: Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: enabled
                ? const Color(0xFFA2AFBE)
                : Theme.of(context).disabledColor,
          ),
          const SizedBox(width: 10),
          Text(label),
        ],
      ),
    );
    final action = await showMenu<_TabAction>(
      context: context,
      position: RelativeRect.fromRect(
        position & Size.zero,
        Offset.zero & overlay.size,
      ),
      popUpAnimationStyle: AnimationStyle.noAnimation,
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(minWidth: 188, maxWidth: 280),
      items: [
        item(_TabAction.create, Icons.add, 'New tab'),
        item(
          _TabAction.duplicate,
          Icons.copy_all_outlined,
          'Duplicate tab',
          enabled: _canRestore(address),
        ),
        item(
          _TabAction.copyAddress,
          Icons.link,
          'Copy address',
          enabled:
              address.startsWith('https://') || address.startsWith('http://'),
        ),
        const PopupMenuDivider(height: 9, indent: 10, endIndent: 10),
        item(
          _TabAction.close,
          Icons.close,
          'Close tab',
          enabled: _tabs.length > 1,
        ),
      ],
    );
    if (!mounted || _switching || !_tabs.contains(id) || action == null) return;
    switch (action) {
      case _TabAction.create:
        await _selectTab(_nextTab++);
      case _TabAction.duplicate:
        await _selectTab(_nextTab++, initialAddress: address);
      case _TabAction.copyAddress:
        await Clipboard.setData(ClipboardData(text: address));
      case _TabAction.close:
        if (id == _currentTab) {
          _closeTab();
          return;
        }
        _switching = true;
        try {
          final closed = await _surfaceController.closeBackgroundTab(id);
          if (!mounted) return;
          if (closed) {
            setState(() => _forgetTab(id));
            _revealTab();
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Could not close the background tab.'),
              ),
            );
          }
        } finally {
          _switching = false;
        }
    }
  }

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
    String? initialAddress,
  }) async {
    if (_switching || !_surfaceController.isAttached || id == _currentTab) {
      return;
    }
    _switching = true;
    _switchTarget = id;
    _clearPopup();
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
        if (close) _forgetTab(old);
        _currentTab = id;
        _statusText = null;
        _surfaceError = null;
        _addressController.text =
            _drafts[id] ?? _addresses[id] ?? 'about:blank';
      });
      _revealTab();
      final target = reopen ? _closedTabs.removeLast() : initialAddress;
      if (target != null && target != 'about:blank') {
        _loadQuickSite(target);
      } else if (adding) {
        _focusAddressBar();
      } else {
        _surfaceController.requestFocus();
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

  static const _welcomeUrl =
      'data:text/html;charset=utf-8,<html><body><h1>Hello from Servo</h1>'
      '<p>Rendered inside Flutter.</p>'
      '<p><a href="$servoDemosUrl">Explore Servo demos</a></p></body></html>';
  late String _content = widget.initialUrl ?? _welcomeUrl;
  FlutterServoContentType _contentType = FlutterServoContentType.url;
  int _reloadRevision = 0;
  int get _zoomPercent => _zooms[_currentTab] ?? 100;
  bool _isLoading = false;
  PlatformException? _surfaceError;
  FlutterServoLoadProgress _loadProgress = FlutterServoLoadProgress.complete;
  bool _canGoBack = false;
  bool _canGoForward = false;
  _ViewportMode _viewportMode = _ViewportMode.desktop;
  List<String> _bookmarks = const [];
  BrowserPanel? _panel;
  final GlobalKey _viewportKey = GlobalKey(debugLabel: 'servo-viewport');
  late bool _deferChrome;
  Timer? _chromeTimer;

  void _togglePanel(BrowserPanel panel) {
    setState(() => _panel = _panel == panel ? null : panel);
  }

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
    // Only the Windows launcher defers first-frame toolbar shader compilation.
    _deferChrome = widget.deferChrome;
    if (_deferChrome) {
      _chromeTimer = Timer(const Duration(milliseconds: 500), () {
        setState(() => _deferChrome = false);
      });
    }
  }

  @override
  void dispose() {
    _chromeTimer?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_handleBrowserKeyEvent);
    _browserFocusNode.dispose();
    for (final log in _consoles.values) {
      log.dispose();
    }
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

  Future<void> _toggleBookmark({String? remove}) async {
    final address = remove ?? _bookmarkableAddress;
    if (address == null || _bookmarkUpdateInFlight) {
      return;
    }
    setState(() => _bookmarkUpdateInFlight = true);
    try {
      await _bookmarksReady;
      final bookmarks = [..._bookmarks];
      if (!bookmarks.remove(address) && remove == null) {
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

  bool get _usesDesktopServo =>
      resolveFlutterServoBackend(FlutterServoBackend.auto) ==
      FlutterServoBackend.servo;

  void _setZoom(int percent) {
    setState(() => _zooms[_currentTab] = percent.clamp(50, 300));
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
    if (_addressFocusNode.hasFocus)
      const SingleActivator(LogicalKeyboardKey.escape): () {
        _drafts.remove(_currentTab);
        _addressController.text = _addresses[_currentTab] ?? 'about:blank';
        _focusAddressBar();
      },
    if (Platform.isLinux || Platform.isWindows) ...{
      const SingleActivator(LogicalKeyboardKey.f12, includeRepeats: false):
          _toggleConsole,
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
    if (_usesDesktopServo) ...{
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
      LogicalKeyboardKey.keyB,
      control: true,
      includeRepeats: false,
    ): () =>
        _togglePanel(BrowserPanel.bookmarks),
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
    _clearPopup();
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
    if (_surfaceController.isAttached) _surfaceController.requestFocus();
    setState(() {
      _content = target;
      _drafts.remove(_currentTab);
      _addressController.text = target;
      _statusText = null;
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
    _clearPopup();
    setState(() {
      _drafts.remove(_currentTab);
      _addressController.text = _addresses[_currentTab] ?? 'about:blank';
      _statusText = null;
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
      if (_surfaceController.isAttached) _surfaceController.requestFocus();
      setState(() {
        // FlutterServoSurface trims content before sending it to the renderer.
        _demoDocuments[html.trim()] = demo;
        _content = html;
        _drafts.remove(_currentTab);
        _statusText = null;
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
        final id = _switchTarget ?? _currentTab;
        if (_addresses[id] != address &&
            id == _currentTab &&
            !_addressFocusNode.hasFocus) {
          _drafts.remove(id);
        }
        _addresses[id] = address;
        if (id == _currentTab &&
            !_drafts.containsKey(id) &&
            _addressController.text != address) {
          _addressController.text = address;
        }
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
    if (progress == FlutterServoLoadProgress.started) _clearPopup();
    setState(() {
      _loadProgress = progress;
      if (progress == FlutterServoLoadProgress.started) {
        _statusText = null;
        _icons.remove(_switchTarget ?? _currentTab);
      }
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
                if (!_deferChrome && (Platform.isLinux || Platform.isWindows))
                  _TabStrip(
                    tabs: _tabs,
                    current: _currentTab,
                    scroll: _tabScroll,
                    labelFor: _labelFor,
                    icons: _icons,
                    loading: _isLoading,
                    onSelect: _selectTab,
                    onContextMenu: _showTabMenu,
                    onAdd: () => _selectTab(_nextTab++),
                    onClose: _closeTab,
                    onMove: (from, to) => setState(() {
                      _tabs.insert(to, _tabs.removeAt(from));
                    }),
                  ),
                if (!_deferChrome)
                  _BrowserToolbar(
                    addressController: _addressController,
                    onEdit: (text) => _drafts[_currentTab] = text,
                    zoom: _zoomPercent,
                    onResetZoom: () => _setZoom(100),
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
                    panel: _panel,
                    onPanel: _togglePanel,
                    onSubmit: _navigate,
                    onViewportModeChanged: _setViewportMode,
                  ),
                Expanded(
                  child: BrowserWorkspace(
                    panel: _panel,
                    bookmarks: _bookmarks,
                    address: _addressController.text,
                    onRemove: _bookmarkUpdateInFlight
                        ? null
                        : (url) => _toggleBookmark(remove: url),
                    onOpenUrl: _loadQuickSite,
                    onOpenDemo: _openDemo,
                    onClose: () => setState(() => _panel = null),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: _BrowserViewport(
                        key: _viewportKey,
                        controller: _surfaceController,
                        content: _content,
                        contentType: _contentType,
                        reloadRevision: _reloadRevision,
                        pageZoom: _zoomPercent / 100,
                        onWheelZoom: _usesDesktopServo
                            ? (steps) => _setZoom(_zoomPercent + 10 * steps)
                            : null,
                        loadProgress: _loadProgress,
                        viewportMode: _viewportMode,
                        onLoadProgressChanged: _handleLoadProgress,
                        onNavigationStateChanged: _handleNavigationState,
                        onTitleChanged: _handleTitle,
                        onFaviconChanged: _handleIcon,
                        statusText: _statusText,
                        onPopupBlocked: _popupBlocked,
                        onPickUploadFiles:
                            Platform.isLinux || Platform.isWindows
                            ? _pickUploadFiles
                            : null,
                        onPointerDown: _rememberLink,
                        onConsoleMessage: _usesDesktopServo ? _log : null,
                        onStatusTextChanged: (text) =>
                            setState(() => _statusText = text),
                        onQuickSite: _loadQuickSite,
                        error: _surfaceError,
                        onError: _handleSurfaceError,
                        onRetry: _reload,
                      ),
                    ),
                  ),
                ),
                if (_consoleOpen)
                  SizedBox(
                    height: (MediaQuery.sizeOf(context).height * 0.35).clamp(
                      120.0,
                      360.0,
                    ),
                    child: DevConsole(
                      key: ValueKey(_currentTab),
                      log: _consoles[_currentTab] ??= ConsoleLog(),
                      onClose: _toggleConsole,
                      evaluate: (script) => _surfaceController
                          .evaluateInConsole(script, tab: _currentTab),
                    ),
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
    required this.icons,
    required this.loading,
    required this.onSelect,
    required this.onContextMenu,
    required this.onAdd,
    required this.onClose,
    required this.onMove,
  });

  final List<int> tabs;
  final int current;
  final ScrollController scroll;
  final String Function(int) labelFor;
  final Map<int, Uint8List> icons;
  final bool loading;
  final ValueChanged<int> onSelect;
  final void Function(int, Offset) onContextMenu;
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
                                  onSecondaryTapUp: (details) =>
                                      onContextMenu(id, details.globalPosition),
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
                                        else if (icons[id] case final icon?)
                                          Image.memory(
                                            icon,
                                            width: 16,
                                            height: 16,
                                            excludeFromSemantics: true,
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

class _BrowserToolbar extends StatelessWidget {
  const _BrowserToolbar({
    required this.addressController,
    required this.onEdit,
    required this.zoom,
    required this.onResetZoom,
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
    required this.panel,
    required this.onPanel,
    required this.onSubmit,
    required this.onViewportModeChanged,
  });

  final TextEditingController addressController;
  final ValueChanged<String> onEdit;
  final int zoom;
  final VoidCallback onResetZoom;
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
  final BrowserPanel? panel;
  final ValueChanged<BrowserPanel> onPanel;
  final VoidCallback onSubmit;
  final ValueChanged<_ViewportMode> onViewportModeChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                tooltip: isLoading ? 'Loading page' : 'Reload',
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
            onChanged: onEdit,
            focusNode: addressFocusNode,
            onSubmitted: (_) => onSubmit(),
            textInputAction: TextInputAction.go,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              isDense: true,
              suffix: zoom == 100
                  ? null
                  : TextButton(
                      onPressed: onResetZoom,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text('$zoom%', semanticsLabel: 'Reset page zoom'),
                    ),
              prefixIcon: const Icon(Icons.travel_explore_outlined, size: 19),
              suffixIcon: IconButton(
                tooltip: 'Open address',
                onPressed: onSubmit,
                icon: const Icon(Icons.arrow_forward_rounded, size: 19),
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
              IconButton(
                key: const ValueKey('demos-menu'),
                tooltip: 'Embedding demos',
                isSelected: panel == BrowserPanel.demos,
                onPressed: () => onPanel(BrowserPanel.demos),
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
              IconButton(
                key: const ValueKey('bookmarks-menu'),
                tooltip: 'Bookmarks',
                isSelected: panel == BrowserPanel.bookmarks,
                onPressed: () => onPanel(BrowserPanel.bookmarks),
                icon: const Icon(Icons.bookmarks_outlined),
              ),
            ],
          );

          if (compact) {
            final mobile = viewportMode == _ViewportMode.mobile;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(child: address),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: mobile
                          ? 'Switch to desktop viewport'
                          : 'Switch to mobile viewport',
                      icon: Icon(
                        mobile
                            ? Icons.phone_android_outlined
                            : Icons.desktop_windows_outlined,
                      ),
                      onPressed: () => onViewportModeChanged(
                        mobile ? _ViewportMode.desktop : _ViewportMode.mobile,
                      ),
                    ),
                  ],
                ),
                Row(children: [navigation, const Spacer(), bookmarkControls]),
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
    super.key,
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
    required this.onFaviconChanged,
    required this.onConsoleMessage,
    required this.onStatusTextChanged,
    required this.statusText,
    required this.onPopupBlocked,
    required this.onPickUploadFiles,
    required this.onPointerDown,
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
  final ValueChanged<Uint8List?> onFaviconChanged;
  final void Function(int, String, String)? onConsoleMessage;
  final ValueChanged<String?> onStatusTextChanged;
  final String? statusText;
  final VoidCallback onPopupBlocked;
  final Future<List<Uri>> Function(List<String>, bool)? onPickUploadFiles;
  final ValueChanged<PointerDownEvent> onPointerDown;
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
            onFaviconChanged: onFaviconChanged,
            onConsoleMessage: onConsoleMessage,
            onStatusTextChanged: onStatusTextChanged,
            onPopupBlocked: onPopupBlocked,
            onPickUploadFiles: onPickUploadFiles,
            onError: onError,
            enableContextMenu: true,
            enableJavaScriptDialogs: true,
            enableBeforeUnload: true,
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
            onFaviconChanged: onFaviconChanged,
            onConsoleMessage: onConsoleMessage,
            onStatusTextChanged: onStatusTextChanged,
            onPopupBlocked: onPopupBlocked,
            onPickUploadFiles: onPickUploadFiles,
            onError: onError,
            enableContextMenu: true,
            enableJavaScriptDialogs: true,
            enableBeforeUnload: true,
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
                      child: Listener(
                        onPointerDown: onPointerDown,
                        child: surface,
                      ),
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
          if (error == null && statusText?.isNotEmpty == true)
            Positioned(
              bottom: 0,
              left: 0,
              child: IgnorePointer(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.75,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xFF171D24),
                    borderRadius: BorderRadius.only(
                      topRight: Radius.circular(8),
                    ),
                  ),
                  child: Text(
                    statusText!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(fontSize: 12),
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
