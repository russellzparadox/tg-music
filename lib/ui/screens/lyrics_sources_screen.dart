import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lyrics/lyrics_provider.dart';
import '../../state/lyrics_providers.dart';
import '../theme/apple_style.dart';
import '../widgets/oneui_dialog.dart';

/// Settings › Lyrics sources: the providers in the order they are asked, each
/// with an on/off switch and a drag handle.
class LyricsSourcesScreen extends ConsumerWidget {
  const LyricsSourcesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(lyricsSettingsProvider);
    final notifier = ref.read(lyricsSettingsProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final apple = context.apple;
    return Scaffold(
      // Apple style: inset-grouped list on the grouped background.
      backgroundColor: apple?.groupedBackground,
      appBar: AppBar(
        title: const Text('Lyrics sources'),
        actions: [
          TextButton(
            onPressed: () async {
              final ok = await showAppDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Reset lyrics sources to default order?'),
                  content: const Text(
                    'The order and the on/off switches go back to the defaults.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              );
              if (ok == true) notifier.reset();
            },
            child: const Text('Reset'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
            child: Text(
              'Sources are asked from top to bottom until one has lyrics. '
              'If one cannot be reached, the next is tried. Drag to reorder.',
              style: apple == null
                  ? tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)
                  : tt.bodySmall,
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              buildDefaultDragHandles: false,
              proxyDecorator: apple == null
                  ? null
                  : (child, _, _) =>
                        Material(color: Colors.transparent, child: child),
              itemCount: settings.order.length,
              onReorderItem: notifier.move,
              itemBuilder: (context, i) {
                final id = settings.order[i];
                final info = LyricsProviderInfo.byId(id);
                final on = settings.isEnabled(id);
                final last = i == settings.order.length - 1;
                return Padding(
                  key: ValueKey(id),
                  padding: EdgeInsets.only(bottom: apple == null ? 8 : 0),
                  child: Material(
                    color: apple?.groupedCell ?? cs.surfaceContainerLow,
                    borderRadius: apple == null
                        ? BorderRadius.circular(16)
                        : BorderRadius.vertical(
                            top: Radius.circular(
                              i == 0 ? AppleTokens.cellRadius : 0,
                            ),
                            bottom: Radius.circular(
                              last ? AppleTokens.cellRadius : 0,
                            ),
                          ),
                    clipBehavior: Clip.antiAlias,
                    child: Container(
                      // Hairline between grouped rows (Apple style).
                      decoration: apple == null || last
                          ? null
                          : BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: apple.separator,
                                  width: 0.5,
                                ),
                              ),
                            ),
                      child: SwitchListTile(
                        value: on,
                        onChanged: (v) => notifier.setEnabled(id, v),
                        title: Text(info?.name ?? id),
                        subtitle: Text(info?.blurb ?? ''),
                        secondary: ReorderableDragStartListener(
                          index: i,
                          child: Semantics(
                            label: 'Reorder ${info?.name ?? id}',
                            // 12 + 24 icon + 12 = a 48 dp touch target.
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(Icons.drag_handle_rounded),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
