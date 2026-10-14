/// One timed line of synced lyrics. An empty [text] is an instrumental gap.
class LyricLine {
  const LyricLine({required this.time, required this.text});
  final Duration time;
  final String text;
}

// [mm:ss], [m:ss], [mm:ss.xx], [mm:ss.xxx]; minutes may exceed 59.
final RegExp _timeTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _offsetTag =
    RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);
// Enhanced LRC word timing, e.g. <00:12.30>, removed from the text.
final RegExp _wordTag = RegExp(r'<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>');

/// Parses LRC text into time-sorted lines. Pure, so it can run anywhere.
///
/// Several leading tags on one line produce one [LyricLine] each. A positive
/// `[offset:]` (ms) means the lyrics appear earlier, so it is subtracted.
/// Other metadata tags are ignored. Consecutive empty lines collapse to one.
List<LyricLine> parseLrc(String raw) {
  final offsetMs = _readOffsetMs(raw);
  final entries = <_Entry>[];
  var order = 0;
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    var rest = rawLine.replaceFirst('﻿', '').trimLeft();
    final times = <Duration>[];
    while (true) {
      final m = _timeTag.matchAsPrefix(rest);
      if (m == null) break;
      times.add(_tagDuration(m));
      rest = rest.substring(m.end);
    }
    if (times.isEmpty) continue;
    final text = rest.replaceAll(_wordTag, '').trim();
    for (final t in times) {
      var time = t - Duration(milliseconds: offsetMs);
      if (time < Duration.zero) time = Duration.zero;
      entries.add(_Entry(time, order++, text));
    }
  }

  // Stable by construction: ties keep the order they appeared in the file.
  entries.sort((a, b) {
    final byTime = a.time.compareTo(b.time);
    return byTime != 0 ? byTime : a.order.compareTo(b.order);
  });

  final lines = <LyricLine>[];
  for (final e in entries) {
    if (e.text.isEmpty && lines.isNotEmpty && lines.last.text.isEmpty) {
      continue;
    }
    lines.add(LyricLine(time: e.time, text: e.text));
  }
  return lines;
}

/// True when the text carries at least two timestamp tags, so it is LRC and
/// not a plain text that happens to contain one bracket.
bool looksSynced(String raw) => _timeTag.allMatches(raw).length >= 2;

/// Index of the last line whose time is at or before [position] plus 150 ms
/// (the highlight leads the audio slightly). -1 before the first line.
/// [lines] must be sorted by time, as [parseLrc] returns them.
int activeLineIndex(List<LyricLine> lines, Duration position) {
  final limit = position + const Duration(milliseconds: 150);
  var lo = 0;
  var hi = lines.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (lines[mid].time <= limit) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo - 1;
}

int _readOffsetMs(String raw) {
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final m = _offsetTag.firstMatch(rawLine.trim());
    if (m != null) return int.parse(m.group(1)!);
  }
  return 0;
}

Duration _tagDuration(Match m) {
  final minutes = int.parse(m.group(1)!);
  final seconds = int.parse(m.group(2)!);
  // "xx" is hundredths, "xxx" milliseconds, a single digit tenths.
  var millis = 0;
  final frac = m.group(3);
  if (frac != null) {
    final padded = frac.padRight(3, '0');
    millis = int.parse(padded.substring(0, 3));
  }
  return Duration(minutes: minutes, seconds: seconds, milliseconds: millis);
}

class _Entry {
  const _Entry(this.time, this.order, this.text);
  final Duration time;
  final int order;
  final String text;
}
