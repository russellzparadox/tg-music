import 'package:handy_tdlib/api.dart' as td;

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'td_client.dart';

/// Outcome of deleting a track's message from its Telegram chat (package J).
enum DeleteResult { deleted, notAllowed, failed }

/// Deletes the Telegram message behind a track. This cannot be undone, so the
/// UI confirms first (see `deleteFromChatWithUi`).
///
/// Without a [client] nothing is deleted and the result is
/// [DeleteResult.failed].
class MessageDeleteService {
  MessageDeleteService([this.client]);

  final TdClient? client;

  /// Deletes the message for everyone when allowed. When the user can only
  /// remove it for themselves, [confirmSelfOnly] decides (no callback or a
  /// "no" means [DeleteResult.notAllowed]).
  Future<DeleteResult> deleteFromChat(
    Track t, {
    Future<bool> Function()? confirmSelfOnly,
  }) async {
    // A device song has no Telegram message: never send a delete for it.
    if (t.isDevice || t.isYoutube) return DeleteResult.notAllowed;
    final c = client;
    if (c == null) return DeleteResult.failed;
    try {
      // Loads the message into TDLib's cache; properties need it.
      await c.send<td.TdObject>(
        td.GetMessage(chatId: t.chatId, messageId: t.messageId),
      );
      final props = await c.send<td.MessageProperties>(
        td.GetMessageProperties(chatId: t.chatId, messageId: t.messageId),
      );
      final bool revoke;
      if (props.canBeDeletedForAllUsers) {
        revoke = true;
      } else if (props.canBeDeletedOnlyForSelf) {
        if (confirmSelfOnly == null || !await confirmSelfOnly()) {
          return DeleteResult.notAllowed;
        }
        revoke = false;
      } else {
        return DeleteResult.notAllowed;
      }
      await c.send<td.TdObject>(
        td.DeleteMessages(
          chatId: t.chatId,
          messageIds: [t.messageId],
          revoke: revoke,
        ),
      );
      return DeleteResult.deleted;
    } catch (e) {
      Diagnostics.log('delete', '${t.id}: request failed: $e');
      return DeleteResult.failed;
    }
  }
}
