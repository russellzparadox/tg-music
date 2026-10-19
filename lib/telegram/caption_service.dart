import 'dart:async';

import 'package:handy_tdlib/api.dart' as td;

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../core/text.dart';
import '../data/library_repository.dart';
import 'td_client.dart';

/// Returns the text posted with a song's message. A track whose caption is
/// not stored yet is fetched once with GetMessage and saved, so later calls
/// (and later sessions) read it from the library. Concurrent requests for the
/// same track share one fetch.
class CaptionService {
  CaptionService({
    required this.client,
    required this.repo,
    this.timeout = const Duration(seconds: 10),
  });

  final TdClient client;
  final LibraryRepository repo;
  final Duration timeout;

  final _inflight = <String, Future<String?>>{};

  /// The stored caption when known (may be ''), otherwise the fetched one.
  /// Null when the message could not be read; nothing is saved then.
  Future<String?> captionFor(Track t) {
    final known = t.caption;
    // A device song has no Telegram message, so its caption is never fetched.
    if (known != null || t.isDevice || t.isYoutube) {
      return Future.value(known ?? '');
    }
    final pending = _inflight[t.id];
    if (pending != null) return pending;
    // A block body: an arrow would return the map's Future and wait on itself.
    final future = _fetch(t).whenComplete(() {
      _inflight.remove(t.id);
    });
    _inflight[t.id] = future;
    return future;
  }

  Future<String?> _fetch(Track t) async {
    try {
      final message = await client.send<td.Message>(
        td.GetMessage(chatId: t.chatId, messageId: t.messageId),
        timeout: timeout,
      );
      final content = message.content;
      final text = switch (content) {
        td.MessageAudio() => content.caption.text,
        td.MessageDocument() => content.caption.text,
        _ => '',
      };
      final caption = sanitizeUtf16(text).trim();
      await repo.setCaption(t.id, caption);
      return caption;
    } catch (e) {
      Diagnostics.log('caption', 'failed for ${t.id}: $e');
      return null;
    }
  }
}
