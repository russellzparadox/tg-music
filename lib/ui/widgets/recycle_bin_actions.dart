import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/diagnostics.dart';
import '../../core/models/track.dart';
import '../../data/recycle_bin_dao.dart';
import '../../player/player_service.dart';
import '../../state/providers.dart';
import '../../state/recycle_bin_providers.dart';
import '../../state/storage_providers.dart';
import '../../telegram/message_delete_service.dart';
import '../util/errors.dart';
import '../util/format.dart';
import 'oneui_dialog.dart';

/// The service that deletes messages in Telegram chats. A provider so tests
/// can swap in a fake.
final messageDeleteServiceProvider = Provider<MessageDeleteService>(
  (ref) => MessageDeleteService(ref.watch(tdClientProvider)),
);

/// Moves the tracks to the recycle bin (hidden from the library, restorable).
/// Tracks in the queue leave it; the playing one skips to the next.
Future<void> moveToRecycleBin(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {
  if (tracks.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final dao = ref.read(recycleBinDaoProvider);
  final player = _playerOrNull(ref);
  final ids = [for (final t in tracks) t.id];
  try {
    await recycleTracks(dao, player, ids);
  } catch (e, st) {
    Diagnostics.recordError('recycle', e, st);
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(friendlyError(e)),
      ),
    );
    return;
  }
  Diagnostics.log('recycle', 'moved ${ids.length} to recycle bin');
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(
        ids.length == 1
            ? 'Moved to recycle bin'
            : '${songCountLabel(ids.length)} moved to recycle bin',
      ),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          dao.restore(ids).catchError((Object e) {
            Diagnostics.log('recycle', 'undo failed: $e');
          });
        },
      ),
    ),
  );
}

/// Hides [ids] and takes them out of the player's queue. Separate from the
/// UI so tests can run it without a widget tree.
@visibleForTesting
Future<void> recycleTracks(
  RecycleBinDao dao,
  PlayerService? player,
  List<String> ids,
) async {
  await dao.hide(ids);
  if (player != null) removeTracksFromQueue(player, ids.toSet());
}

/// Removes every queue entry whose track is in [ids]. Other entries go first
/// (highest index first so indexes stay valid) and the current track last, so
/// the player continues with a track that stays.
@visibleForTesting
void removeTracksFromQueue(PlayerService player, Set<String> ids) {
  final snap = player.snapshot;
  final queue = snap.queue;
  final current = snap.index;
  var removeCurrent = false;
  for (var i = queue.length - 1; i >= 0; i--) {
    if (!ids.contains(queue[i].id)) continue;
    if (i == current) {
      removeCurrent = true;
      continue;
    }
    player.removeFromQueue(i);
  }
  if (removeCurrent) {
    final newIndex = player.snapshot.index;
    if (newIndex != null) player.removeFromQueue(newIndex);
  }
}

/// Deletes the tracks' messages from their Telegram chats, after confirmation.
/// Does nothing unless the Danger zone setting allows it.
Future<void> deleteFromChatWithUi(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {
  // Device songs are not in a Telegram chat: only chat songs can be deleted.
  tracks = [
    for (final t in tracks)
      if (!t.isDevice) t,
  ];
  if (tracks.isEmpty || !ref.read(allowChatDeleteProvider)) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final service = ref.read(messageDeleteServiceProvider);
  final dao = ref.read(recycleBinDaoProvider);
  final player = _playerOrNull(ref);

  final chatTitles = <int, String>{};
  try {
    final chats = await ref.read(sourceChatsProvider.future);
    for (final c in chats) {
      chatTitles[c.chatId] = c.title;
    }
  } catch (_) {
    // Titles are only for the dialog; ids are enough to delete.
  }
  if (!context.mounted) return;

  final confirmed = await _confirmDelete(context, tracks, chatTitles);
  if (!confirmed || !context.mounted) return;

  bool? selfOnlyAnswer; // asked at most once per batch
  final summary = await runChatDelete(
    tracks: tracks,
    service: service,
    dao: dao,
    clearFile: (t) async {
      if (!t.isDownloaded) return;
      try {
        await ref.read(cacheManagerProvider).clearTrack(t);
      } catch (e) {
        Diagnostics.log('delete', '${t.id}: local file not removed: $e');
      }
    },
    removeFromQueue: player == null
        ? null
        : (ids) => removeTracksFromQueue(player, ids),
    confirmSelfOnly: () async {
      if (selfOnlyAnswer != null) return selfOnlyAnswer!;
      if (!context.mounted) return selfOnlyAnswer = false;
      return selfOnlyAnswer = await _confirmSelfOnly(context);
    },
  );

  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(summary.message),
    ),
  );
}

/// Counts of one delete-from-chat run.
class ChatDeleteSummary {
  int deleted = 0;
  int notAllowed = 0;
  int failed = 0;

  /// "Deleted 2. 1 couldn't be deleted (no permission)."
  String get message {
    final parts = <String>[
      if (deleted > 0 || (notAllowed == 0 && failed == 0)) 'Deleted $deleted',
      if (notAllowed > 0) "$notAllowed couldn't be deleted (no permission)",
      if (failed > 0) '$failed failed, check your connection',
    ];
    return parts.join('. ');
  }
}

/// Deletes each track's message, then its local file and its library row.
/// A track that was not deleted keeps its row.
@visibleForTesting
Future<ChatDeleteSummary> runChatDelete({
  required List<Track> tracks,
  required MessageDeleteService service,
  required RecycleBinDao dao,
  required Future<void> Function(Track t) clearFile,
  void Function(Set<String> ids)? removeFromQueue,
  Future<bool> Function()? confirmSelfOnly,
}) async {
  final summary = ChatDeleteSummary();
  final gone = <String>[];
  for (final t in tracks) {
    final result = await service.deleteFromChat(
      t,
      confirmSelfOnly: confirmSelfOnly,
    );
    Diagnostics.log('delete', '${t.id}: ${result.name}');
    switch (result) {
      case DeleteResult.deleted:
        summary.deleted++;
        await clearFile(t);
        gone.add(t.id);
      case DeleteResult.notAllowed:
        summary.notAllowed++;
      case DeleteResult.failed:
        summary.failed++;
    }
  }
  if (gone.isNotEmpty) {
    removeFromQueue?.call(gone.toSet());
    await dao.removeRows(gone);
  }
  return summary;
}

/// Asks the user to confirm turning on deletion from Telegram chats. Returns
/// true only when the user ticks the checkbox and taps "Turn on".
Future<bool> confirmEnableChatDelete(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await showAppDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _EnableChatDeleteDialog(),
  );
  return result == true;
}

class _EnableChatDeleteDialog extends StatefulWidget {
  const _EnableChatDeleteDialog();

  @override
  State<_EnableChatDeleteDialog> createState() =>
      _EnableChatDeleteDialogState();
}

class _EnableChatDeleteDialogState extends State<_EnableChatDeleteDialog> {
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      icon: Icon(Icons.warning_rounded, color: scheme.error),
      title: const Text('Delete songs from Telegram?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This lets TG Music permanently delete the message that contains '
            'a song from the Telegram chat it came from, for everyone in that '
            "chat if you have the right. This can't be undone, not even from "
            'Telegram.',
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _understood,
            onChanged: (v) => setState(() => _understood = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('I understand this is permanent'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: _understood ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Turn on'),
        ),
      ],
    );
  }
}

/// Lists at most this many song titles in the confirmation dialog.
const _maxListed = 5;

Future<bool> _confirmDelete(
  BuildContext context,
  List<Track> tracks,
  Map<int, String> chatTitles,
) async {
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final titles = [for (final t in tracks.take(_maxListed)) t.title];
  final more = tracks.length - titles.length;
  final chats = {for (final t in tracks) chatTitles[t.chatId] ?? 'Unknown chat'}
      .toList();
  final result = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(Icons.delete_forever_rounded, color: scheme.error),
      title: Text(
        tracks.length == 1
            ? 'Delete from Telegram?'
            : 'Delete ${songCountLabel(tracks.length)} from Telegram?',
      ),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final title in titles)
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleSmall,
            ),
          if (more > 0) Text('and $more more', style: textTheme.bodyMedium),
          const SizedBox(height: 12),
          Text(
            '${chats.length == 1 ? 'Chat' : 'Chats'}: ${chats.join(', ')}',
            style: textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            "The messages are deleted from Telegram. This can't be undone.",
            style: textTheme.bodyMedium?.copyWith(color: scheme.error),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete forever'),
        ),
      ],
    ),
  );
  return result == true;
}

Future<bool> _confirmSelfOnly(BuildContext context) async {
  final scheme = Theme.of(context).colorScheme;
  final result = await showAppDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(Icons.warning_rounded, color: scheme.error),
      title: const Text('Remove only for you?'),
      content: const Text(
        'You can only remove it for yourself in this chat. Others in the chat '
        'keep the message.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Skip'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Remove for me'),
        ),
      ],
    ),
  );
  return result == true;
}

/// The player, or null where none is set up (some widget tests).
PlayerService? _playerOrNull(WidgetRef ref) {
  try {
    return ref.read(playerServiceProvider);
  } catch (_) {
    return null;
  }
}
