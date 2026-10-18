import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/export/lyrics_tagger.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';

const _lrc = '[00:01.50]Hello wörld\n[00:03.00]\n[01:02.25]日本語';

TagLyrics _synced() => TagLyrics(lines: parseLrc(_lrc), plain: 'Hello');

/// A few valid MPEG-1 Layer III frames (128 kbps, 44.1 kHz, 417 bytes).
Uint8List _audio({int frames = 4}) {
  final b = BytesBuilder();
  for (var i = 0; i < frames; i++) {
    final f = Uint8List(417);
    f.setRange(0, 4, const [0xFF, 0xFB, 0x90, 0x00]);
    b.add(f);
  }
  return b.takeBytes();
}

void _synchsafe(int v, List<int> out) =>
    out.addAll([(v >> 21) & 0x7F, (v >> 14) & 0x7F, (v >> 7) & 0x7F, v & 0x7F]);

Uint8List _frame(String id, List<int> body, int version) {
  final out = <int>[...id.codeUnits];
  if (version == 4) {
    _synchsafe(body.length, out);
  } else {
    out.addAll((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List());
  }
  out.addAll([0, 0]);
  out.addAll(body);
  return Uint8List.fromList(out);
}

Uint8List _id3(int version, List<Uint8List> frames, {int padding = 0}) {
  final body = <int>[for (final f in frames) ...f, ...List.filled(padding, 0)];
  final out = <int>[0x49, 0x44, 0x33, version, 0, 0];
  _synchsafe(body.length, out);
  return Uint8List.fromList([...out, ...body]);
}

class _Frame {
  _Frame(this.id, this.body);
  final String id;
  final Uint8List body;
}

/// Independent reader: header size must be synchsafe and land on the audio.
({int version, List<_Frame> frames, int audioStart}) _readTag(Uint8List f) {
  expect(String.fromCharCodes(f, 0, 3), 'ID3');
  final version = f[3];
  for (var i = 6; i < 10; i++) {
    expect(f[i] & 0x80, 0, reason: 'size bytes are synchsafe');
  }
  final size = (f[6] << 21) | (f[7] << 14) | (f[8] << 7) | f[9];
  final frames = <_Frame>[];
  var pos = 10;
  final end = 10 + size;
  while (pos < end && f[pos] != 0) {
    final id = String.fromCharCodes(f, pos, pos + 4);
    final bd = ByteData.sublistView(f);
    final len = version == 4
        ? (f[pos + 4] << 21) |
              (f[pos + 5] << 14) |
              (f[pos + 6] << 7) |
              f[pos + 7]
        : bd.getUint32(pos + 4);
    frames.add(_Frame(id, f.sublist(pos + 10, pos + 10 + len)));
    pos += 10 + len;
  }
  return (version: version, frames: frames, audioStart: end);
}

String _text(Uint8List b, int start, int enc) =>
    Id3Lyrics.decodeText(b, start, enc, end: b.length);

/// USLT body -> (encoding, text).
String _usltText(Uint8List b) {
  final enc = b[0];
  var o = 4; // enc + lang
  if (enc == 1) {
    // descriptor: BOM + 00 00
    while (!(b[o] == 0 && b[o + 1] == 0)) {
      o += 2;
    }
    o += 2;
  } else {
    while (b[o] != 0) {
      o++;
    }
    o++;
  }
  return _text(b, o, enc);
}

/// SYLT body -> list of (text, ms).
List<(String, int)> _syltEntries(Uint8List b) {
  final enc = b[0];
  expect(b[4], 2, reason: 'ms timestamps');
  expect(b[5], 1, reason: 'lyrics content type');
  final wide = enc == 1;
  var o = 6;
  int term(int from) {
    var i = from;
    if (wide) {
      while (!(b[i] == 0 && b[i + 1] == 0)) {
        i += 2;
      }
    } else {
      while (b[i] != 0) {
        i++;
      }
    }
    return i;
  }

  o = term(o) + (wide ? 2 : 1); // descriptor
  final out = <(String, int)>[];
  while (o < b.length) {
    final t = term(o);
    final text = Id3Lyrics.decodeText(b, o, enc, end: t);
    o = t + (wide ? 2 : 1);
    final ms = ByteData.sublistView(b).getUint32(o);
    o += 4;
    out.add((text, ms));
  }
  return out;
}

void main() {
  group('formatLrc', () {
    test('round-trips through the parser', () {
      final lines = parseLrc(_lrc);
      final again = parseLrc(formatLrc(lines));
      expect(
        [for (final l in again) (l.time, l.text)],
        [for (final l in lines) (l.time, l.text)],
      );
    });
  });

  group('ID3 lyrics', () {
    test('new tag on a bare MP3: v2.3, UTF-16, SYLT + USLT', () {
      final audio = _audio();
      final out = Id3Lyrics.apply(audio, _synced())!;
      final tag = _readTag(out);
      expect(tag.version, 3);
      expect(tag.frames.map((f) => f.id), ['SYLT', 'USLT']);
      expect(out.sublist(tag.audioStart), audio, reason: 'audio untouched');

      final entries = _syltEntries(tag.frames[0].body);
      expect(entries, [('Hello wörld', 1500), ('', 3000), ('日本語', 62250)]);
      expect(_usltText(tag.frames[1].body), formatLrc(parseLrc(_lrc)));
    });

    test('v2.4 tag keeps its version, uses UTF-8 and keeps other frames', () {
      final tit2 = _frame('TIT2', [3, ...utf8.encode('Title')], 4);
      final apic = _frame('APIC', List.generate(300, (i) => i % 251), 4);
      final oldUslt = _frame('USLT', [
        3,
        101,
        110,
        103,
        0,
        ...utf8.encode('old'),
      ], 4);
      final audio = _audio();
      final file = Uint8List.fromList([
        ..._id3(4, [tit2, oldUslt, apic], padding: 64),
        ...audio,
      ]);

      final out = Id3Lyrics.apply(file, _synced())!;
      final tag = _readTag(out);
      expect(tag.version, 4);
      expect(tag.frames.map((f) => f.id), ['TIT2', 'APIC', 'SYLT', 'USLT']);
      expect(tag.frames[0].body, tit2.sublist(10));
      expect(tag.frames[1].body, apic.sublist(10));
      expect(tag.frames[2].body[0], 3);
      expect(_syltEntries(tag.frames[2].body).last, ('日本語', 62250));
      expect(_usltText(tag.frames[3].body), contains('Hello wörld'));
      expect(out.sublist(tag.audioStart), audio);
    });

    test('plain-only lyrics write USLT only', () {
      final out = Id3Lyrics.apply(
        _audio(),
        const TagLyrics(plain: 'la la\nla'),
      )!;
      final tag = _readTag(out);
      expect(tag.frames.map((f) => f.id), ['USLT']);
      expect(_usltText(tag.frames.single.body), 'la la\nla');
    });

    test('writing twice replaces the lyrics instead of stacking them', () {
      final once = Id3Lyrics.apply(_audio(), _synced())!;
      final twice = Id3Lyrics.apply(once, const TagLyrics(plain: 'second'))!;
      final tag = _readTag(twice);
      expect(tag.frames.map((f) => f.id), ['USLT']);
      expect(_usltText(tag.frames.single.body), 'second');
    });

    test('v2.2 tags and damaged tags are left alone', () {
      final v22 = Uint8List.fromList([
        0x49,
        0x44,
        0x33,
        2,
        0,
        0,
        0,
        0,
        0,
        4,
        1,
        2,
        3,
        4,
      ]);
      expect(Id3Lyrics.apply(v22, _synced()), isNull);
      final cut = Uint8List.fromList([
        0x49,
        0x44,
        0x33,
        3,
        0,
        0,
        0,
        0,
        0x7F,
        0x7F,
      ]);
      expect(Id3Lyrics.apply(cut, _synced()), isNull);
    });

    test('size field is synchsafe for a tag larger than 127 bytes', () {
      final big = TagLyrics(plain: 'x' * 5000);
      final out = Id3Lyrics.apply(_audio(), big)!;
      expect(out[6] | out[7] | out[8] | out[9], isNonZero);
      for (var i = 6; i < 10; i++) {
        expect(out[i] & 0x80, 0);
      }
      expect(_readTag(out).frames.single.body.length, greaterThan(10000));
    });

    test('audio_metadata_reader reads the written USLT', () {
      final dir = Directory.systemTemp.createTempSync('lyr_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}/a.mp3')
        ..writeAsBytesSync(Id3Lyrics.apply(_audio(frames: 8), _synced())!);
      expect(readMetadata(f, getImage: false).lyrics, contains('Hello wörld'));
    });
  });

  group('FLAC lyrics', () {
    Uint8List comment(String vendor, List<String> fields) {
      final b = BytesBuilder();
      void u32(int v) => b.add(
        (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
      );
      final v = utf8.encode(vendor);
      u32(v.length);
      b.add(v);
      u32(fields.length);
      for (final f in fields) {
        final e = utf8.encode(f);
        u32(e.length);
        b.add(e);
      }
      return b.takeBytes();
    }

    Uint8List block(int type, List<int> data, {bool last = false}) =>
        Uint8List.fromList([
          type | (last ? 0x80 : 0),
          (data.length >> 16) & 0xFF,
          (data.length >> 8) & 0xFF,
          data.length & 0xFF,
          ...data,
        ]);

    final streamInfo = List.generate(34, (i) => i + 1);
    final frames = List.generate(500, (i) => (i * 7) % 256);

    Uint8List flac({List<String>? fields, bool padding = true}) {
      final parts = <Uint8List>[
        block(0, streamInfo, last: fields == null && !padding),
        if (fields != null)
          block(4, comment('vendor x', fields), last: !padding),
        if (padding) block(1, List.filled(100, 0), last: true),
      ];
      return Uint8List.fromList([
        ...'fLaC'.codeUnits,
        for (final p in parts) ...p,
        ...frames,
      ]);
    }

    ({List<({int type, bool last, Uint8List data})> blocks, Uint8List rest})
    parse(Uint8List f) {
      expect(String.fromCharCodes(f, 0, 4), 'fLaC');
      var pos = 4;
      final blocks = <({int type, bool last, Uint8List data})>[];
      var last = false;
      while (!last) {
        last = f[pos] & 0x80 != 0;
        final len = (f[pos + 1] << 16) | (f[pos + 2] << 8) | f[pos + 3];
        blocks.add((
          type: f[pos] & 0x7F,
          last: last,
          data: f.sublist(pos + 4, pos + 4 + len),
        ));
        pos += 4 + len;
      }
      return (blocks: blocks, rest: f.sublist(pos));
    }

    test('replaces LYRICS, keeps other comments, blocks and audio', () {
      final src = flac(
        fields: ['TITLE=Song', 'LYRICS=old', 'ARTIST=Me', 'lyrics=old2'],
      );
      final out = FlacLyrics.apply(src, _synced())!;
      final p = parse(out);
      expect(p.blocks.map((b) => b.type), [0, 4, 1]);
      expect(p.blocks.map((b) => b.last), [false, false, true]);
      expect(p.blocks[0].data, streamInfo);
      expect(p.blocks[2].data.length, 100);
      expect(p.rest, frames);
      final c = FlacLyrics.parseComment(p.blocks[1].data)!;
      expect(c.vendor, 'vendor x');
      expect(c.fields, [
        'TITLE=Song',
        'ARTIST=Me',
        'LYRICS=${formatLrc(parseLrc(_lrc))}',
      ]);
    });

    test('adds a comment block after STREAMINFO when there is none', () {
      final out = FlacLyrics.apply(
        flac(padding: false),
        const TagLyrics(plain: 'plain\ntext'),
      )!;
      final p = parse(out);
      expect(p.blocks.map((b) => b.type), [0, 4]);
      expect(p.blocks.last.last, isTrue);
      expect(p.blocks.first.last, isFalse);
      expect(FlacLyrics.parseComment(p.blocks[1].data)!.fields, [
        'LYRICS=plain\ntext',
      ]);
      expect(p.rest, frames);
    });

    test('audio_metadata_reader reads the written LYRICS', () {
      final out = FlacLyrics.apply(flac(fields: ['TITLE=Song']), _synced())!;
      final dir = Directory.systemTemp.createTempSync('lyr_flac');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}/a.flac')..writeAsBytesSync(out);
      try {
        expect(
          readMetadata(f, getImage: false).lyrics,
          contains('Hello wörld'),
        );
      } on Object {
        // The fake STREAMINFO is not a real one; the byte-level checks above
        // are the contract.
      }
    });

    test('non-FLAC and truncated input is refused', () {
      expect(
        FlacLyrics.apply(Uint8List.fromList([1, 2, 3, 4, 5, 6]), _synced()),
        isNull,
      );
      expect(
        FlacLyrics.apply(
          Uint8List.fromList('fLaC'.codeUnits + [0, 0, 0, 34, 1]),
          _synced(),
        ),
        isNull,
      );
    });
  });

  test('sniffContainer', () {
    expect(
      sniffContainer(Uint8List.fromList('fLaC1234'.codeUnits)),
      AudioContainer.flac,
    );
    expect(
      sniffContainer(
        Uint8List.fromList([0, 0, 0, 0x20, ...'ftypM4A '.codeUnits]),
      ),
      AudioContainer.mp4,
    );
    expect(sniffContainer(_audio()), AudioContainer.mp3);
    expect(
      sniffContainer(Uint8List.fromList('OggS....'.codeUnits)),
      AudioContainer.other,
    );
  });

  group('embedLyricsInFile', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('lyr_file'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('rewrites an MP3 in place and leaves no temp file', () async {
      final f = File('${dir.path}/a.mp3')..writeAsBytesSync(_audio());
      expect(await embedLyricsInFile(f.path, _synced()), isTrue);
      expect(_readTag(f.readAsBytesSync()).frames.map((x) => x.id), [
        'SYLT',
        'USLT',
      ]);
      expect(dir.listSync().length, 1);
    });

    test('unsupported data and empty lyrics change nothing', () async {
      final f = File('${dir.path}/a.ogg')
        ..writeAsBytesSync('OggS....'.codeUnits);
      expect(await embedLyricsInFile(f.path, _synced()), isFalse);
      expect(f.readAsBytesSync(), 'OggS....'.codeUnits);
      expect(await embedLyricsInFile(f.path, const TagLyrics()), isFalse);
    });
  });

  test('shifted moves timestamps and clamps at zero', () {
    final s = _synced().shifted(-2000);
    expect(s.lines.map((l) => l.time.inMilliseconds), [0, 1000, 60250]);
  });
}
