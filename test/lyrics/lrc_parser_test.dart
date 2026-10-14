import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';

void main() {
  group('parseLrc', () {
    test('reads mm:ss.xx, mm:ss.xxx, mm:ss and m:ss tags', () {
      final lines = parseLrc(
        '[00:01.50]hundredths\n'
        '[00:02.250]milliseconds\n'
        '[00:03]whole\n'
        '[0:04.5]short minutes\n',
      );
      expect(lines.map((l) => l.time), [
        const Duration(milliseconds: 1500),
        const Duration(milliseconds: 2250),
        const Duration(seconds: 3),
        const Duration(seconds: 4, milliseconds: 500),
      ]);
      expect(lines.map((l) => l.text), [
        'hundredths',
        'milliseconds',
        'whole',
        'short minutes',
      ]);
    });

    test('minutes may exceed 59', () {
      final lines = parseLrc('[75:00.00]late');
      expect(lines.single.time, const Duration(minutes: 75));
    });

    test('one line with several leading tags yields one line per tag', () {
      final lines = parseLrc('[00:10.00][01:20.00]chorus');
      expect(lines.length, 2);
      expect(lines[0].time, const Duration(seconds: 10));
      expect(lines[1].time, const Duration(minutes: 1, seconds: 20));
      expect(lines.every((l) => l.text == 'chorus'), isTrue);
    });

    test('offset is subtracted and clamped at zero', () {
      final lines = parseLrc(
        '[offset:+500]\n'
        '[00:01.00]early\n'
        '[00:00.20]clamped\n',
      );
      expect(lines[0].time, Duration.zero);
      expect(lines[1].time, const Duration(milliseconds: 500));
    });

    test('negative offset delays the lines', () {
      final lines = parseLrc('[offset:-300]\n[00:01.00]late');
      expect(lines.single.time, const Duration(milliseconds: 1300));
    });

    test('ignores other metadata tags', () {
      final lines = parseLrc(
        '[ar:Artist]\n[ti:Title]\n[al:Album]\n[by:someone]\n[length:03:05]\n'
        '[00:05.00]line',
      );
      expect(lines.single.text, 'line');
    });

    test('strips enhanced word tags and trims text', () {
      final lines = parseLrc('[00:12.00]  <00:12.30>hello <00:12.80>world  ');
      expect(lines.single.text, 'hello world');
    });

    test('keeps empty lines but collapses consecutive ones', () {
      final lines = parseLrc(
        '[00:01.00]a\n'
        '[00:02.00]\n'
        '[00:03.00]\n'
        '[00:04.00]\n'
        '[00:05.00]b\n',
      );
      expect(lines.map((l) => l.text), ['a', '', 'b']);
      expect(lines[1].time, const Duration(seconds: 2));
    });

    test('sorts by time, keeping file order for equal times', () {
      final lines = parseLrc(
        '[00:05.00]third\n'
        '[00:01.00]first\n'
        '[00:01.00]second\n',
      );
      expect(lines.map((l) => l.text), ['first', 'second', 'third']);
    });

    test('skips lines without a timestamp and handles CRLF and BOM', () {
      final lines = parseLrc(
        '﻿[00:01.00]one\r\nno timestamp here\r\n[00:02.00]two\r\n',
      );
      expect(lines.map((l) => l.text), ['one', 'two']);
    });

    test('empty input gives no lines', () {
      expect(parseLrc(''), isEmpty);
    });
  });

  group('looksSynced', () {
    test('needs at least two timestamp tags', () {
      expect(looksSynced('[00:01.00]one'), isFalse);
      expect(looksSynced('[00:01.00]one\n[00:02.00]two'), isTrue);
    });

    test('plain text is not synced', () {
      expect(looksSynced('Just words [in brackets]'), isFalse);
    });
  });

  group('activeLineIndex', () {
    final lines = parseLrc(
      '[00:01.00]a\n[00:02.00]b\n[00:05.00]c\n',
    );

    test('-1 before the first line', () {
      expect(activeLineIndex(lines, Duration.zero), -1);
      expect(activeLineIndex(lines, const Duration(milliseconds: 800)), -1);
    });

    test('a line becomes active 150 ms before its time', () {
      expect(activeLineIndex(lines, const Duration(milliseconds: 850)), 0);
      expect(activeLineIndex(lines, const Duration(milliseconds: 1000)), 0);
      expect(activeLineIndex(lines, const Duration(milliseconds: 1849)), 0);
      expect(activeLineIndex(lines, const Duration(milliseconds: 1850)), 1);
    });

    test('the last line stays active to the end', () {
      expect(activeLineIndex(lines, const Duration(minutes: 9)), 2);
    });

    test('empty list is always -1', () {
      expect(activeLineIndex(const [], const Duration(seconds: 3)), -1);
    });
  });
}
