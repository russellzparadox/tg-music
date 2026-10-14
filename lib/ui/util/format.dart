import 'package:flutter/painting.dart' show FontFeature;

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';

String _two(int n) => n.toString().padLeft(2, '0');

/// 3:05 or 1:02:09.
String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '${d.inMinutes}:${_two(s)}';
}

/// "3 min ago", "5 h ago", "2024-03-01", or "never".
String timeAgo(DateTime? t) {
  if (t == null) return 'never';
  final diff = DateTime.now().difference(t);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inHours < 1) return '${diff.inMinutes} min ago';
  if (diff.inDays < 1) return '${diff.inHours} h ago';
  if (diff.inDays < 30) return '${diff.inDays} d ago';
  return '${t.year}-${_two(t.month)}-${_two(t.day)}';
}

String sortLabel(TrackSort sort) => switch (sort) {
      TrackSort.title => 'Title',
      TrackSort.artist => 'Artist',
      TrackSort.album => 'Album',
      TrackSort.genre => 'Genre',
      TrackSort.year => 'Year',
      TrackSort.duration => 'Duration',
      TrackSort.dateAdded => 'Date added',
      TrackSort.playCount => 'Play count',
    };

String songCountLabel(int count) => count == 1 ? '1 song' : '$count songs';

/// Tabular figures so changing digits do not jitter (durations, counters).
const tabularFigures = [FontFeature.tabularFigures()];

/// "Artist · Album"; album is dropped when unknown or the same as the title.
String trackSubtitle(Track t) {
  final parts = <String>[t.artist];
  final album = t.album.trim();
  if (album.isNotEmpty &&
      album != Track.unknownAlbum &&
      album.toLowerCase() != t.title.trim().toLowerCase()) {
    parts.add(album);
  }
  return parts.join(' · ');
}
