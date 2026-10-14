import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/telegram/download_service.dart';

/// Deterministic bytes, so a mix-up between offsets shows up as a mismatch.
Uint8List _content(int n) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (i * 31 + i ~/ 7) & 0xff));

/// Writes [bytes] to [path] in steps, the way TDLib grows a download. Stops
/// after [stopAt] bytes when given, to simulate a download that stalls.
class _Downloader {
  _Downloader(this.path, this.bytes, {this.stopAt});

  final String path;
  final Uint8List bytes;
  final int? stopAt;
  static const chunkSize = 100 * 1024;
  int written = 0;
  final _grew = StreamController<void>.broadcast();

  /// Fires after every step that made the file grow.
  Stream<void> get grew => _grew.stream;

  /// Contiguous bytes available from [offset], as TDLib reports them.
  Future<int> prefixSize(int offset) async => max(0, written - offset);

  Future<void> run() async {
    final file = await File(path).open(mode: FileMode.write);
    try {
      final limit = stopAt ?? bytes.length;
      while (written < limit) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final end = min(min(written + chunkSize, bytes.length), limit);
        await file.writeFrom(bytes, written, end);
        await file.flush();
        written = end;
        _grew.add(null);
      }
    } finally {
      await file.close();
    }
  }

  Future<void> close() => _grew.close();
}

Future<List<int>> _collect(Stream<List<int>> stream) async {
  final out = <int>[];
  await for (final chunk in stream) {
    out.addAll(chunk);
  }
  return out;
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tg_range_test');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Stream<List<int>> readWhileGrowing(
    _Downloader downloader,
    int start,
    int end, {
    Duration stallTimeout = const Duration(seconds: 30),
  }) =>
      readFileRange(
        start: start,
        end: end,
        prefixSize: downloader.prefixSize,
        path: () async => downloader.path,
        fileUpdates: downloader.grew,
        label: 'test',
        stallTimeout: stallTimeout,
        pollInterval: const Duration(milliseconds: 20),
        chunkSize: 64 * 1024,
      );

  test('readRange yields the whole file while it grows', () async {
    final bytes = _content(1024 * 1024);
    final downloader = _Downloader('${dir.path}/full.bin', bytes);
    final writing = downloader.run();

    final out = await _collect(
      readWhileGrowing(downloader, 0, bytes.length),
    );
    await writing;
    await downloader.close();

    expect(out.length, bytes.length);
    expect(out, bytes);
  });

  test('readRange yields a mid-file range', () async {
    final bytes = _content(1024 * 1024);
    final downloader = _Downloader('${dir.path}/mid.bin', bytes);
    final writing = downloader.run();

    final out = await _collect(
      readWhileGrowing(downloader, 300000, 700000),
    );
    await writing;
    await downloader.close();

    expect(out.length, 400000);
    expect(out, bytes.sublist(300000, 700000));
  });

  test('readRange fails with a timeout when the file stops growing', () async {
    final bytes = _content(1024 * 1024);
    final downloader = _Downloader('${dir.path}/stalled.bin', bytes, stopAt: 200000);
    final writing = downloader.run();

    final received = <int>[];
    Object? error;
    try {
      await for (final chunk in readWhileGrowing(
        downloader,
        0,
        bytes.length,
        stallTimeout: const Duration(milliseconds: 300),
      )) {
        received.addAll(chunk);
      }
    } catch (e) {
      error = e;
    }
    await writing;
    await downloader.close();

    expect(error, isA<TimeoutException>());
    expect(received.length, 200000, reason: 'bytes on disk are delivered before the stall');
    expect(received, bytes.sublist(0, 200000));
  });
}
