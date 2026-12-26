import 'package:material_ui/material_ui.dart';

import 'demos.dart';

enum BrowserPanel { bookmarks, demos }

class BrowserWorkspace extends StatelessWidget {
  const BrowserWorkspace({
    super.key,
    required this.panel,
    required this.bookmarks,
    required this.address,
    required this.onRemove,
    required this.onOpenUrl,
    required this.onOpenDemo,
    required this.onClose,
    required this.child,
  });

  final BrowserPanel? panel;
  final List<String> bookmarks;
  final String address;
  final ValueChanged<String>? onRemove;
  final ValueChanged<String> onOpenUrl;
  final ValueChanged<BrowserDemo> onOpenDemo;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const width = 288.0;
        final docked = constraints.maxWidth >= 800;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Keep the same native surface mounted across layout changes.
            Padding(
              padding: EdgeInsets.only(
                right: docked && panel != null ? width : 0,
              ),
              child: child,
            ),
            if (panel != null) ...[
              if (!docked)
                ModalBarrier(
                  color: Colors.black45,
                  onDismiss: onClose,
                  semanticsLabel: 'Close sidebar',
                ),
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(width: width, child: _sidebar(docked)),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _sidebar(bool docked) {
    final demos = panel == BrowserPanel.demos;
    return Material(
      color: const Color(0xFF171D24),
      shape: const Border(left: BorderSide(color: Color(0xFF34404C))),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 18, right: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    demos ? 'Embedding demos' : 'Bookmarks',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Close sidebar',
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListTileTheme(
              dense: true,
              selectedTileColor: const Color(0xFF382A25),
              selectedColor: const Color(0xFFFFB599),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              child: _entries(docked),
            ),
          ),
        ],
      ),
    );
  }

  Widget _entries(bool docked) {
    final demos = panel == BrowserPanel.demos;
    return ListView.builder(
      key: ValueKey(panel),
      padding: const EdgeInsets.all(8),
      itemCount: demos
          ? BrowserDemo.values.length + 1
          : bookmarks.isEmpty
          ? 1
          : bookmarks.length,
      itemBuilder: (context, index) {
        if (demos) {
          if (index == BrowserDemo.values.length) {
            return ListTile(
              leading: const Icon(Icons.public),
              title: const Text('Servo demos'),
              subtitle: const Text('demo.servo.org'),
              selected: address == servoDemosUrl,
              onTap: () {
                if (!docked) onClose();
                onOpenUrl(servoDemosUrl);
              },
            );
          }
          final demo = BrowserDemo.values[index];
          final (icon, hint) = switch (demo) {
            BrowserDemo.controls => (
              Icons.tune_rounded,
              'Design a trail postcard',
            ),
            BrowserDemo.login => (
              Icons.lock_outline,
              'Try a mock consent flow',
            ),
            BrowserDemo.licenses => (
              Icons.policy_outlined,
              'Search and expand notices',
            ),
            BrowserDemo.documentation => (
              Icons.menu_book_outlined,
              'Explore offline help',
            ),
            BrowserDemo.video => (
              Icons.play_circle_outline,
              'Test remote video playback',
            ),
          };
          return ListTile(
            leading: Icon(icon),
            title: Text(demo.label),
            subtitle: Text(hint),
            selected: address == 'demo:${demo.id}',
            onTap: () {
              if (!docked) onClose();
              onOpenDemo(demo);
            },
          );
        }
        if (bookmarks.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Use the star in the toolbar to save a page here.'),
          );
        }
        final url = bookmarks[index];
        final uri = Uri.tryParse(url);
        return ListTile(
          key: ValueKey(url),
          selected: address == url,
          title: Text(
            uri?.host ?? url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Tooltip(
            message: url,
            child: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          trailing: IconButton(
            tooltip: 'Remove $url',
            icon: const Icon(
              Icons.star_rounded,
              size: 18,
              color: Color(0xFFFFB599),
            ),
            onPressed: onRemove == null ? null : () => onRemove!(url),
          ),
          onTap: () {
            if (!docked) onClose();
            onOpenUrl(url);
          },
        );
      },
    );
  }
}
