import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/tg_chat.dart';
import '../../core/text.dart';
import '../../data/library_repository.dart';
import '../../state/device_music_providers.dart';
import '../../state/songs_chat_filter_provider.dart';
import '../../state/sources_providers.dart';
import '../theme/apple_style.dart';
import 'apple_list.dart';

/// Chat ids of the saved filter that are still source chats. Before the chats
/// load, the saved selection as it is.
final _chipSelectionProvider = Provider<Set<int>>((ref) {
  final selected = ref.watch(songsChatFilterProvider);
  final known = ref.watch(filterChatsProvider).value;
  if (known == null) return selected;
  // "On this device" and "YouTube Music" are known while they have songs.
  final ids = {
    for (final c in known) c.chatId,
    ...ref.watch(sourceFilterIdsProvider),
  };
  return selected.where(ids.contains).toSet();
});

/// Compact filter chip for the source chats: "All chats", the chat's title
/// when one is selected, or "N chats". Tapping it opens [showChatFilterSheet].
/// Hidden while the chats load or when there are none. Reusable anywhere in a
/// row; it reads [songsChatFilterProvider] itself.
class ChatFilterChip extends ConsumerWidget {
  const ChatFilterChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chats = ref.watch(filterChatsProvider).value;
    final pseudo = ref.watch(sourceFilterIdsProvider);
    if (chats == null || (chats.isEmpty && pseudo.isEmpty)) {
      return const SizedBox.shrink();
    }
    final selected = ref.watch(_chipSelectionProvider);
    final active = selected.isNotEmpty;
    final t = context.apple;

    final String label;
    if (selected.isEmpty) {
      label = 'All chats';
    } else if (selected.length == 1) {
      final id = selected.first;
      var title = switch (id) {
        LibraryRepository.deviceChatId => 'On this device',
        LibraryRepository.youtubeChatId => 'YouTube Music',
        _ => '1 chat',
      };
      for (final c in chats) {
        if (c.chatId == id) title = c.title;
      }
      label = title;
    } else {
      label = '${selected.length} chats';
    }

    return SizedBox(
      height: 48,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16),
          child: FilterChip(
            key: const ValueKey('chat-filter-chip'),
            shape: t == null ? const StadiumBorder() : null,
            // Material keeps its default outline; the filled styles drop it.
            side: t == null ? null : BorderSide.none,
            showCheckmark: false,
            selected: active,
            selectedColor: t?.accent,
            labelStyle: t == null
                ? null
                : Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: active ? Colors.white : t.label),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
                  const Icon(Icons.arrow_drop_down_rounded, size: 20),
                ],
              ),
            ),
            onSelected: (_) => showChatFilterSheet(context),
            // The inline clear (x) only while a filter is active.
            onDeleted: active
                ? () => ref.read(songsChatFilterProvider.notifier).clear()
                : null,
            deleteIcon: const Icon(Icons.close_rounded, size: 18),
            deleteButtonTooltipMessage: 'Clear chat filter',
          ),
        ),
      ),
    );
  }
}

/// Opens the "Filter by chat" bottom sheet.
Future<void> showChatFilterSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const ChatFilterSheet(),
  );
}

/// Modal sheet to pick source chats: search, Select all / Clear, and one
/// checkbox row per chat. Selected chats come first, then by song count.
/// Changes apply to the Songs list at once and persist through the provider.
class ChatFilterSheet extends ConsumerStatefulWidget {
  const ChatFilterSheet({super.key});

  @override
  ConsumerState<ChatFilterSheet> createState() => _ChatFilterSheetState();
}

class _ChatFilterSheetState extends ConsumerState<ChatFilterSheet> {
  final _search = TextEditingController();
  String _query = '';

  /// Taken once when the sheet opens, so a row does not jump while it is
  /// being ticked.
  late final List<SourceChat> _order;

  @override
  void initState() {
    super.initState();
    final chats = ref.read(filterChatsProvider).value ?? const <SourceChat>[];
    final selected = ref.read(songsChatFilterProvider);
    _order = [...chats]
      ..sort((a, b) {
        final bySelected = (selected.contains(a.chatId) ? 0 : 1).compareTo(
          selected.contains(b.chatId) ? 0 : 1,
        );
        if (bySelected != 0) return bySelected;
        final byCount = b.trackCount.compareTo(a.trackCount);
        if (byCount != 0) return byCount;
        return a.title.compareTo(b.title);
      });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apple = context.apple;
    final selected = ref.watch(songsChatFilterProvider);
    final notifier = ref.read(songsChatFilterProvider.notifier);

    final needle = normalizeChatSearch(_query);
    final visible = needle.isEmpty
        ? _order
        : [
            for (final c in _order)
              if (normalizeChatSearch(c.title).contains(needle)) c,
          ];
    // The pseudo-source rows lead the list: "On this device" and "YouTube
    // Music", each only while it has songs.
    final pseudo = ref.watch(sourceFilterIdsProvider);
    final deviceCount = ref.watch(deviceSongCountProvider).value ?? 0;
    final ytCount = ref.watch(youtubeSongCountProvider).value ?? 0;
    bool matches(String label) =>
        needle.isEmpty || normalizeChatSearch(label).contains(needle);
    final deviceOn = pseudo.contains(LibraryRepository.deviceChatId);
    final ytOn = pseudo.contains(LibraryRepository.youtubeChatId);
    final showDevice = deviceOn && matches('On this device');
    final showYoutube = ytOn && matches('YouTube Music');
    final headerRows = (showDevice ? 1 : 0) + (showYoutube ? 1 : 0);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        // Dragging the sheet down past its minimum closes it.
        shouldCloseOnMinExtent: true,
        builder: (context, scrollController) => Material(
          color: apple?.elevated ?? scheme.surfaceContainerLow,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(apple == null ? 28 : 18),
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  'Filter by chat',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: apple != null
                    ? SizedBox(
                        height: 36,
                        child: AppleSearchField(
                          controller: _search,
                          margin: EdgeInsets.zero,
                          placeholder: 'Search chats',
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      )
                    : TextField(
                        controller: _search,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'Search chats',
                          prefixIcon: const Icon(Icons.search),
                          isDense: true,
                          filled: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(28),
                            borderSide: BorderSide.none,
                          ),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear search',
                                  icon: const Icon(Icons.close),
                                  onPressed: () {
                                    _search.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                        ),
                      ),
              ),
              Row(
                children: [
                  TextButton(
                    onPressed: () => notifier.setAll(
                      needle.isEmpty
                          ? {
                              for (final c in _order) c.chatId,
                              if (deviceOn) LibraryRepository.deviceChatId,
                              if (ytOn) LibraryRepository.youtubeChatId,
                            }
                          : {
                              ...selected,
                              for (final c in visible) c.chatId,
                              if (showDevice) LibraryRepository.deviceChatId,
                              if (showYoutube) LibraryRepository.youtubeChatId,
                            },
                    ),
                    child: const Text('Select all'),
                  ),
                  TextButton(
                    onPressed: selected.isEmpty ? null : notifier.clear,
                    child: const Text('Clear'),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: visible.isEmpty && headerRows == 0
                    ? Center(
                        child: Text(
                          'No chats match "${_query.trim()}"',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        padding: const EdgeInsets.only(bottom: 16),
                        itemCount: visible.length + headerRows,
                        itemBuilder: (context, i) {
                          var j = i;
                          if (showDevice) {
                            if (j == 0) {
                              return CheckboxListTile(
                                key: const ValueKey('chat-sheet-device'),
                                value: selected.contains(
                                  LibraryRepository.deviceChatId,
                                ),
                                onChanged: (_) => notifier.toggle(
                                  LibraryRepository.deviceChatId,
                                ),
                                secondary: const CircleAvatar(
                                  radius: 18,
                                  child: Icon(Icons.phone_android_rounded),
                                ),
                                title: const Text('On this device'),
                                subtitle: Text(_songCount(deviceCount)),
                              );
                            }
                            j--;
                          }
                          if (showYoutube) {
                            if (j == 0) {
                              return CheckboxListTile(
                                key: const ValueKey('chat-sheet-youtube'),
                                value: selected.contains(
                                  LibraryRepository.youtubeChatId,
                                ),
                                onChanged: (_) => notifier.toggle(
                                  LibraryRepository.youtubeChatId,
                                ),
                                secondary: const CircleAvatar(
                                  radius: 18,
                                  child: Icon(
                                    Icons.play_circle_outline_rounded,
                                  ),
                                ),
                                title: const Text('YouTube Music'),
                                subtitle: Text(_songCount(ytCount)),
                              );
                            }
                            j--;
                          }
                          final chat = visible[j];
                          return CheckboxListTile(
                            key: ValueKey('chat-sheet-${chat.chatId}'),
                            value: selected.contains(chat.chatId),
                            onChanged: (_) => notifier.toggle(chat.chatId),
                            secondary: CircleAvatar(
                              radius: 18,
                              child: Text(initialOf(chat.title)),
                            ),
                            title: Text(
                              chat.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(_songCount(chat.trackCount)),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _songCount(int n) => n == 1 ? '1 song' : '$n songs';

/// Lower-cases [s] and folds the Arabic-script letters that Persian keyboards
/// often type differently (ي ى ك ة), drops ZWNJ, tatweel and harakat, so a
/// search matches regardless of which variant the user or the title uses.
String normalizeChatSearch(String s) {
  final out = StringBuffer();
  for (final r in sanitizeUtf16(s).trim().toLowerCase().runes) {
    switch (r) {
      case 0x200C: // ZWNJ
      case 0x200D: // ZWJ
      case 0x0640: // tatweel
        continue;
      case 0x064A: // ي
      case 0x0649: // ى
        out.writeCharCode(0x06CC); // ی
      case 0x0643: // ك
        out.writeCharCode(0x06A9); // ک
      case 0x0629: // ة
        out.writeCharCode(0x0647); // ه
      default:
        if (r >= 0x064B && r <= 0x065F) continue; // harakat
        out.writeCharCode(r);
    }
  }
  return out.toString();
}
