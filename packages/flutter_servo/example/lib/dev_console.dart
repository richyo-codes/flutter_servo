import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class ConsoleLog extends ChangeNotifier {
  final entries = <(String, String)>[];
  final history = <String>[];

  void add(String level, String text) {
    if (entries.length >= 300) entries.removeAt(0);
    entries.add((level, text));
    notifyListeners();
  }

  void clear() {
    entries.clear();
    notifyListeners();
  }
}

class DevConsole extends StatefulWidget {
  const DevConsole({
    super.key,
    required this.log,
    required this.evaluate,
    required this.onClose,
  });
  final ConsoleLog log;
  final Future<bool> Function(String) evaluate;
  final VoidCallback onClose;

  @override
  State<DevConsole> createState() => _DevConsoleState();
}

class _DevConsoleState extends State<DevConsole> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  int _back = 0;
  String _draft = '';
  static const _mono = TextStyle(
    fontFamily: 'monospace',
    fontSize: 13,
    height: 1.45,
  );

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _recall(int delta) {
    final history = widget.log.history;
    if (_back == 0) _draft = _input.text;
    _back = (_back + delta).clamp(0, history.length);
    _input.text = _back == 0 ? _draft : history[history.length - _back];
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
  }

  Future<void> _run(String input) async {
    _focus.requestFocus();
    if (input.trim().isEmpty) return;
    final log = widget.log;
    _input.clear();
    _back = 0;
    if (log.history.length >= 50) log.history.removeAt(0);
    log.history.add(input);
    log.add('>', input);
    try {
      if (!await widget.evaluate(input) && mounted) {
        log.add(
          'error',
          'Command not accepted. Check the active page and native library version.',
        );
      }
    } on PlatformException catch (error) {
      if (mounted) log.add('error', error.message ?? error.code);
    }
  }

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff0c1117),
    child: Column(
      children: [
        Container(
          color: const Color(0xff19212b),
          height: 36,
          padding: const EdgeInsets.only(left: 14, right: 4),
          child: Row(
            children: [
              const Text(
                'Console',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Clear console',
                iconSize: 17,
                onPressed: () {
                  widget.log.clear();
                  _focus.requestFocus();
                },
                icon: const Icon(Icons.block),
              ),
              IconButton(
                tooltip: 'Close console (F12)',
                iconSize: 17,
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: widget.log,
            builder: (context, _) {
              final entries = widget.log.entries;
              return ListView.builder(
                reverse: true,
                itemCount: entries.length,
                itemBuilder: (context, i) {
                  final (level, text) = entries[entries.length - 1 - i];
                  final color = switch (level) {
                    'error' => const Color(0xffff9385),
                    'warn' => const Color(0xffffce72),
                    'result' => const Color(0xff87e6bd),
                    '>' => const Color(0xff8fcaff),
                    _ => const Color(0xffd1dae3),
                  };
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 3,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 60,
                          child: Text(
                            level,
                            style: _mono.copyWith(color: color),
                          ),
                        ),
                        Expanded(
                          child: SelectableText(
                            text,
                            style: _mono.copyWith(color: color),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        const Divider(height: 1),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _recall(1),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _recall(-1),
            const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
          },
          child: TextField(
            controller: _input,
            focusNode: _focus,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: EdgeInsets.all(12),
              prefixText: '>  ',
              hintText: 'Run JavaScript in this tab',
            ),
            style: _mono,
            onSubmitted: _run,
            onEditingComplete: () {},
          ),
        ),
      ],
    ),
  );
}
