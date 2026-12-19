import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// An HTML select picker in the host overlay, not a new browser window.
class ServoSelect extends StatefulWidget {
  const ServoSelect({super.key, required this.anchor, required this.event});

  final Rect anchor;
  final Map<String, dynamic> event;

  @override
  State<ServoSelect> createState() => _ServoSelectState();
}

class _ServoSelectState extends State<ServoSelect> {
  late final selected = Set<int>.from(widget.event['selected'] as List);
  late final multiple = widget.event['multiple'] == true;
  late final items = widget.event['items'] as List;
  static const rowHeight = 44.0;
  late final scroll = ScrollController(
    initialScrollOffset:
        math.max(
          0,
          items.indexWhere((item) => selected.contains(item['index'])) - 2,
        ) *
        rowHeight,
  );

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final anchor = widget.anchor;
        final width = anchor.width
            .clamp(200.0, 420.0)
            .clamp(0.0, bounds.maxWidth);
        final height = math.min(
          math.min(400.0, bounds.maxHeight),
          items.length * rowHeight + (multiple ? 52 : 0),
        );
        final left = anchor.left.clamp(0.0, bounds.maxWidth - width);
        final top =
            (anchor.bottom + height <= bounds.maxHeight || anchor.top < height
                    ? anchor.bottom
                    : anchor.top - height)
                .clamp(0.0, bounds.maxHeight - height);
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              width: width,
              height: height,
              child: Material(
                color:
                    theme.popupMenuTheme.color ??
                    theme.colorScheme.surfaceContainer,
                elevation: 6,
                shape:
                    theme.popupMenuTheme.shape ??
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        controller: scroll,
                        padding: EdgeInsets.zero,
                        itemExtent: rowHeight,
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final item = items[i];
                          final index = item['index'] as int?;
                          final label = Text(
                            item['label'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          );
                          if (index == null) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: DefaultTextStyle(
                                  style: theme.textTheme.labelMedium!,
                                  child: label,
                                ),
                              ),
                            );
                          }
                          final checked = selected.contains(index);
                          return ListTile(
                            dense: true,
                            title: label,
                            selected: checked,
                            enabled: item['disabled'] != true,
                            trailing: checked
                                ? const Icon(Icons.check, size: 18)
                                : null,
                            onTap: () {
                              if (!multiple) {
                                Navigator.pop(context, [index]);
                              } else {
                                setState(() {
                                  if (!selected.remove(index)) {
                                    selected.add(index);
                                  }
                                });
                              }
                            },
                          );
                        },
                      ),
                    ),
                    if (multiple)
                      SizedBox(
                        height: math.min(52.0, height),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(
                                context,
                                selected.toList()..sort(),
                              ),
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
