import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:handy_tdlib/api.dart' as td;
import 'package:path/path.dart' as p;

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import 'td_client.dart';

/// Fetches Telegram's own album cover thumbnail for tracks that have no cover
/// yet (not downloaded, so no embedded tag cover). At most [maxInFlight] run
/// at once, each track is requested once per session, and failures are
/// remembered so scrolling never causes a retry storm.
class ThumbnailService {
  ThumbnailService({
    required this.client,
    required this.coversDir,
    required this.saveCover,
    required this.isReady,
    this.maxInFlight = 3,
    this.timeout = const Duration(seconds: 10),
  });

  final TdClient client;
  final Future<Directory> Function() coversDir;

  /// Stores the path as the track's cover only if it has none yet.
  final Future<void> Function(String trackId, String path) saveCover;
  final bool Function() isReady;
  final int maxInFlight;
  final Duration timeout;

  final _inflight = <String, Completer<String?>>{};
  final _queue = Queue<Track>();
  final _failed = <String>{};
  var _running = 0;

  /// [priority]: [lowPriority] waits behind everything, [urgentPriority] (the
  /// track now playing) starts at once even when [maxInFlight] is reached.
  static const lowPriority = -1;
  static const normalPriority = 0;
  static const urgentPriority = 1;

  Future<String?> ensureThumb(Track t, {int priority = normalPriority}) {
    final existing = t.coverPath;
    if (existing != null && existing.isNotEmpty && File(existing).existsSync()) {
      return Future.value(existing);
    }
    // A device song has no Telegram message to take a cover from; a YouTube
    // song's cover comes from its image URL (YtPlayback.ensureCover).
    if (t.isDevice || t.isYoutube) return Future.value(null);
    if (_failed.contains(t.id) || !isReady()) return Future.value(null);
    final pending = _inflight[t.id];
    if (pending != null) {
      // A queued request can be promoted; a running one just finishes.
      if (priority > normalPriority) {
        final before = _queue.length;
        _queue.removeWhere((q) => q.id == t.id);
        if (_queue.length != before) _start(t);
      }
      return pending.future;
    }
    final c = Completer<String?>();
    _inflight[t.id] = c;
    if (priority >= urgentPriority) {
      _start(t);
    } else if (priority <= lowPriority) {
      _queue.addFirst(t); // popped last
      _pump();
    } else {
      _queue.add(t);
      _pump();
    }
    return c.future;
  }

  /// Drops [trackId] if it is still waiting for a slot (its row scrolled away).
  /// A request already on the wire finishes normally.
  void cancel(String trackId) {
    final before = _queue.length;
    _queue.removeWhere((t) => t.id == trackId);
    if (_queue.length != before) _inflight.remove(trackId)?.complete(null);
  }

  /// Forgets earlier failures so those tracks are requested again.
  void clearFailures() => _failed.clear();

  void _pump() {
    while (_running < maxInFlight && _queue.isNotEmpty) {
      // Newest request first: it is the row the user is looking at.
      _start(_queue.removeLast());
    }
  }

  void _start(Track t) {
    _running++;
    _run(t).whenComplete(() {
      _running--;
      _pump();
    });
  }

  Future<void> _run(Track t) async {
    String? result;
    try {
      result = await _fetch(t);
    } catch (e) {
      Diagnostics.log('thumb', 'failed for ${t.id}: $e');
    }
    if (result == null) _failed.add(t.id);
    _inflight.remove(t.id)?.complete(result);
  }

  Future<String?> _fetch(Track t) async {
    final message = await client.send<td.Message>(
      td.GetMessage(chatId: t.chatId, messageId: t.messageId),
      timeout: timeout,
    );
    final content = message.content;
    if (content is! td.MessageAudio) return null;
    final audio = content.audio;
    final dir = await coversDir();
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, '${t.remoteUniqueId}_t.jpg'));

    final thumb = audio.albumCoverThumbnail?.file;
    if (thumb != null) {
      var f = thumb;
      if (!f.local.isDownloadingCompleted || f.local.path.isEmpty) {
        f = await client.send<td.File>(
          td.DownloadFile(
            fileId: f.id,
            priority: 1,
            offset: 0,
            limit: 0,
            synchronous: true,
          ),
          timeout: timeout,
        );
      }
      if (f.local.isDownloadingCompleted && File(f.local.path).existsSync()) {
        await File(f.local.path).copy(target.path);
        return _save(t, target.path);
      }
    }
    final mini = audio.albumCoverMinithumbnail;
    if (mini != null) {
      await target.writeAsBytes(base64.decode(mini.data));
      return _save(t, target.path);
    }
    return null;
  }

  Future<String> _save(Track t, String path) async {
    await saveCover(t.id, path);
    return path;
  }
}
