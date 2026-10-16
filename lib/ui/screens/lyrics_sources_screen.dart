import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lyrics/lyrics_provider.dart';
import '../../state/lyrics_providers.dart';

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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lyrics sources'),
        actions: [
          TextButton(onPressed: notifier.reset, child: const Text('Reset')),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
            child: Text(
              'Sources are asked from top to bottom until one has lyrics. '
              'If one cannot be reached, the next is tried. Drag to reorder.',
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              buildDefaultDragHandles: false,
              itemCount: settings.order.length,
              onReorderItem: notifier.move,
              itemBuilder: (context, i) {
                final id = settings.order[i];
                final info = LyricsProviderInfo.byId(id);
                final on = settings.isEnabled(id);
                return Padding(
                  key: ValueKey(id),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: SwitchListTile(
                      value: on,
                      onChanged: (v) => notifier.setEnabled(id, v),
                      title: Text(info?.name ?? id),
                      subtitle: Text(info?.blurb ?? ''),
                      secondary: ReorderableDragStartListener(
                        index: i,
                        child: Semantics(
                          label: 'Reorder ${info?.name ?? id}',
                          child: const Padding(
                            padding: EdgeInsets.all(8),
                            child: Icon(Icons.drag_handle_rounded),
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
