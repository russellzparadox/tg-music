import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../widgets/async_body.dart';
import '../widgets/group_tile.dart';
import '../widgets/message_view.dart';
import '../widgets/oneui_shell.dart';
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
      topInset: context.appleTopInset,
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
                  builder: (_) => const ChatPickerScreen(),
                ),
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
          // A fixed aspect ratio clipped the names under the cover (worse with
          // large system fonts), so size each card as square cover + the
          // real height of its text block.
          return LayoutBuilder(
            builder: (context, constraints) {
              const padding = 16.0;
              const spacing = 12.0;
              final usable = constraints.maxWidth - padding * 2;
              final columns = ((usable + spacing) / (200 + spacing))
                  .ceil()
                  .clamp(1, 12);
              final itemWidth = (usable - spacing * (columns - 1)) / columns;
              return GridView.builder(
                padding: EdgeInsets.fromLTRB(
                  padding,
                  padding + context.appleTopInset,
                  padding,
                  padding + context.appleBottomInset,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: spacing,
                  crossAxisSpacing: spacing,
                  mainAxisExtent:
                      itemWidth + GroupCard.textBlockHeight(context),
                ),
                itemCount: list.length,
                itemBuilder: (_, i) => GroupCard(
                  group: list[i],
                  staggerIndex: i,
                  onTap: () => open(list[i]),
                ),
              );
            },
          );
        }
        return ListView.builder(
          padding: EdgeInsets.only(
            top: context.appleTopInset,
            bottom: 8 + context.appleBottomInset,
          ),
          itemCount: list.length,
          itemBuilder: (context, i) => oneUiCardRow(
            context,
            index: i,
            count: list.length,
            child: GroupListTile(
              group: list[i],
              staggerIndex: i,
              onTap: () => open(list[i]),
            ),
          ),
        );
      },
    );
  }
}
