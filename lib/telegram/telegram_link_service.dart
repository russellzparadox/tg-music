import 'package:flutter/services.dart';
import 'package:handy_tdlib/api.dart' as td;

import '../core/models/track.dart';
import 'td_client.dart';

const _linksChannel = MethodChannel('com.amirhosin.tg_music/links');

/// Builds a `tg://openmessage` URL for a message, or null when the ids cannot
/// be mapped.
///
/// [messageId] is a TDLib message id, which is the server id shifted left by
/// 20 bits; the tg:// scheme wants the server id. Private chats (positive ids)
/// use `user_id`. Supergroups and channels (`-100` prefix) and basic groups
/// use `chat_id` with the prefix removed.
String? buildOpenMessageFallback({required int chatId, required int messageId}) {
  final serverMessageId = messageId >> 20;
  if (serverMessageId <= 0 || chatId == 0) return null;
  if (chatId > 0) {
    return 'tg://openmessage?user_id=$chatId&message_id=$serverMessageId';
  }
  const channelPrefix = 1000000000000; // -100 prefix in the Bot API style id
  final id = chatId <= -channelPrefix ? -chatId - channelPrefix : -chatId;
  return 'tg://openmessage?chat_id=$id&message_id=$serverMessageId';
}

/// Opens a track's message in the official Telegram app.
class TelegramLinkService {
  TelegramLinkService(this.client);

  final TdClient client;

  /// True when some app took the link. Tries TDLib's https link first, then the
  /// tg:// fallback. False means nothing on this phone could open either one.
  Future<bool> openInTelegram(Track t) async {
    final link = await _messageLink(t);
    if (link != null && await _openUrl(link)) return true;

    final fallback = buildOpenMessageFallback(
      chatId: t.chatId,
      messageId: t.messageId,
    );
    if (fallback != null && await _openUrl(fallback)) return true;
    return false;
  }

  Future<String?> _messageLink(Track t) async {
    try {
      final res = await client.send<td.MessageLink>(
        td.GetMessageLink(
          chatId: t.chatId,
          messageId: t.messageId,
          mediaTimestamp: 0,
          forAlbum: false,
          inMessageThread: false,
        ),
      );
      return res.link.isEmpty ? null : res.link;
    } catch (_) {
      // Private chats and saved messages have no shareable link.
      return null;
    }
  }

  Future<bool> _openUrl(String url) async {
    try {
      return await _linksChannel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
