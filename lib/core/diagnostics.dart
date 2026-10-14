import 'dart:async';
import 'dart:collection';

/// A fixed-capacity buffer of text lines. When full, the oldest line is dropped.
class DiagnosticsBuffer {
  DiagnosticsBuffer(this.capacity) : assert(capacity > 0);

  final int capacity;
  final ListQueue<String> _lines = ListQueue<String>();

  void add(String line) {
    _lines.addLast(line);
    while (_lines.length > capacity) {
      _lines.removeFirst();
    }
  }

  /// Oldest first. A copy, so callers cannot change the buffer.
  List<String> get lines => List.unmodifiable(_lines);

  int get length => _lines.length;

  void clear() => _lines.clear();
}

/// In-memory log of recent app events (the last [capacity] lines), shown on the
/// Diagnostics screen and copied for bug reports. Nothing is written to disk.
class Diagnostics {
  Diagnostics._();

  static const int capacity = 500;

  static final DiagnosticsBuffer _buffer = DiagnosticsBuffer(capacity);
  static final StreamController<void> _changes =
      StreamController<void>.broadcast();

  /// Fires after every change to the log: a line added, or the log cleared.
  static Stream<void> get changes => _changes.stream;

  /// Oldest first.
  static List<String> get lines => _buffer.lines;

  /// All lines joined with newlines, ready to copy.
  static String get text => _buffer.lines.join('\n');

  /// Appends `HH:mm:ss.SSS [tag] msg`. A multi-line [msg] becomes several
  /// lines, so the capacity is always counted in lines.
  static void log(String tag, String msg) {
    final stamp = _stamp(DateTime.now());
    final parts = msg.split('\n');
    _buffer.add('$stamp [$tag] ${parts.first}');
    for (final rest in parts.skip(1)) {
      _buffer.add('    $rest');
    }
    _notify();
  }

  /// Logs an error with the first few frames of its stack trace.
  static void recordError(String tag, Object error, [StackTrace? stack]) {
    final frames = (stack?.toString() ?? '')
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .take(6);
    log(tag, 'ERROR $error${frames.isEmpty ? '' : '\n${frames.join('\n')}'}');
  }

  static void clear() {
    _buffer.clear();
    _notify();
  }

  static void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final ms = t.millisecond.toString().padLeft(3, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.$ms';
  }
}
