import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/ui_providers.dart';
import '../widgets/async_body.dart';
import '../widgets/group_tile.dart';
import '../widgets/message_view.dart';
import 'chat_picker_screen.dart';
import 'group_detail_screen.dart';

/// Artists, albums (grid) or genres/years (list) for one [GroupField].
class GroupsTab extends ConsumerWidget {
  const GroupsTab({super.key, required this.field, this.asGrid = false});

  final GroupField field;
  final bool asGrid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupListProvider(field));
    return AsyncBody<List<LibraryGroup>>(
      value: groups,
      skeleton: !asGrid,
      onRetry: () => ref.invalidate(groupListProvider(field)),
      builder: (list) {
        if (list.isEmpty) {
          return MessageView(
            icon: Icons.library_music_outlined,
            title: 'Nothing here yet',
            message: 'Sync your chats to fill this library.',
            action: FilledButton.tonal(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ChatPickerScreen()),
              ),
              child: const Text('Choose chats'),
            ),
          );
        }
        void open(LibraryGroup g) => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => GroupDetailScreen(
                  field: g.field,
                  groupKey: g.key,
                  label: g.label,
                  subtitle: g.subtitle,
                ),
              ),
            );

        if (asGrid) {
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.78,
            ),
            itemCount: list.length,
            itemBuilder: (_, i) =>
                GroupCard(group: list[i], onTap: () => open(list[i])),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: list.length,
          itemBuilder: (_, i) =>
              GroupListTile(group: list[i], onTap: () => open(list[i])),
        );
      },
    );
  }
}
