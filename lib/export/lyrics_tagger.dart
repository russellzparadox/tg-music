import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import '../lyrics/lrc_parser.dart';

/// Lyrics to write into an audio file: timed [lines] when synced, otherwise
/// [plain] text.
class TagLyrics {
  const TagLyrics({this.lines = const [], this.plain});

  final List<LyricLine> lines;
  final String? plain;

  bool get synced => lines.any((l) => l.text.isNotEmpty);

  /// The text for USLT, the Vorbis LYRICS comment and MP4 ©lyr: LRC when the
  /// lyrics are timed (what Namida, Poweramp and Musicolet read), otherwise
  /// the plain text.
  String? get text => synced ? formatLrc(lines) : _clean(plain);

  bool get isEmpty => text == null;

  /// The lines shifted by [ms] (the user's per-track timing fix), never
  /// before zero.
  TagLyrics shifted(int ms) => ms == 0
      ? this
      : TagLyrics(
          lines: [
            for (final l in lines)
              LyricLine(
                time: l.time + Duration(milliseconds: ms) < Duration.zero
                    ? Duration.zero
                    : l.time + Duration(milliseconds: ms),
                text: l.text,
              ),
          ],
          plain: plain,
        );

  static String? _clean(String? s) =>
      s == null || s.trim().isEmpty ? null : s.replaceAll('\r\n', '\n').trim();
}

/// `[mm:ss.xx]text` lines. Minutes may pass 99.
String formatLrc(List<LyricLine> lines) {
  final b = StringBuffer();
  for (final l in lines) {
    final cs = l.time.inMilliseconds ~/ 10;
    final m = cs ~/ 6000;
    final s = (cs ~/ 100) % 60;
    final c = cs % 100;
    b.write(
      '[${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}.'
      '${c.toString().padLeft(2, '0')}]${l.text}\n',
    );
  }
  return b.toString().trimRight();
}

/// Writes [lyrics] into the tags of the audio file at [path], in place, in an
/// isolate. Returns whether the file was changed. MP3 gets SYLT (timed) and
/// USLT, FLAC a LYRICS comment, M4A the ©lyr atom. Other formats, and any
/// error, leave the file untouched and return false.
Future<bool> embedLyricsInFile(String path, TagLyrics lyrics) async {
  if (lyrics.isEmpty) return false;
  try {
    return await Isolate.run(() => _embedSync(path, lyrics));
  } catch (_) {
    return false;
  }
}

enum AudioContainer { mp3, flac, mp4, other }

AudioContainer sniffContainer(Uint8List b) {
  bool at(int o, String s) {
    if (b.length < o + s.length) return false;
    for (var i = 0; i < s.length; i++) {
      if (b[o + i] != s.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (at(0, 'fLaC')) return AudioContainer.flac;
  if (at(4, 'ftyp')) return AudioContainer.mp4;
  if (at(0, 'ID3')) {
    // An ID3 tag can sit in front of FLAC too.
    final end = Id3Lyrics.tagLength(b);
    if (end != null && end < b.length && at(end, 'fLaC')) {
      return AudioContainer.flac;
    }
    return AudioContainer.mp3;
  }
  if (b.length > 2 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) {
    return AudioContainer.mp3;
  }
  return AudioContainer.other;
}

bool _embedSync(String path, TagLyrics lyrics) {
  final file = File(path);
  final bytes = file.readAsBytesSync();
  switch (sniffContainer(bytes)) {
    case AudioContainer.mp3:
      final out = Id3Lyrics.apply(bytes, lyrics);
      if (out == null) return false;
      _replace(file, out);
      return true;
    case AudioContainer.flac:
      final out = FlacLyrics.apply(bytes, lyrics);
      if (out == null) return false;
      _replace(file, out);
      return true;
    case AudioContainer.mp4:
      final text = lyrics.text!;
      updateMetadata(file, (m) {
        if (m is Mp4Metadata) m.lyrics = text;
      });
      return readMetadata(file, getImage: false).lyrics == text;
    case AudioContainer.other:
      return false;
  }
}

/// Writes through a sibling temp file so a failure never leaves half a file.
void _replace(File file, Uint8List data) {
  final tmp = File('${file.path}.lyr');
  tmp.writeAsBytesSync(data, flush: true);
  tmp.renameSync(file.path);
}

int _synchsafeDecode(Uint8List b, int o) =>
    (b[o] << 21) | (b[o + 1] << 14) | (b[o + 2] << 7) | b[o + 3];

void _synchsafeEncode(int v, Uint8List out, int o) {
  out[o] = (v >> 21) & 0x7F;
  out[o + 1] = (v >> 14) & 0x7F;
  out[o + 2] = (v >> 7) & 0x7F;
  out[o + 3] = v & 0x7F;
}

/// ID3v2 lyrics frames: replaces USLT and SYLT, keeps every other frame.
class Id3Lyrics {
  Id3Lyrics._();

  /// Bytes from the start of the file to the end of its ID3v2 tag (header,
  /// body, footer), or null when there is none.
  static int? tagLength(Uint8List b) {
    if (b.length < 10 ||
        b[0] != 0x49 ||
        b[1] != 0x44 ||
        b[2] != 0x33 ||
        b[3] == 0xFF ||
        b[4] == 0xFF) {
      return null;
    }
    for (var i = 6; i < 10; i++) {
      if (b[i] & 0x80 != 0) return null;
    }
    final footer = b[3] == 4 && (b[5] & 0x10) != 0 ? 10 : 0;
    return 10 + _synchsafeDecode(b, 6) + footer;
  }

  /// The file with its ID3v2 tag rewritten to carry [lyrics], or null when
  /// the existing tag is one this cannot safely rewrite (v2.2, damaged).
  static Uint8List? apply(Uint8List file, TagLyrics lyrics) {
    final total = tagLength(file);
    var version = 3; // new tags use 2.3, the most widely read
    var frames = <Uint8List>[];
    var audioStart = 0;
    if (total != null) {
      version = file[3];
      if (version != 3 && version != 4) return null;
      if (total > file.length) return null;
      final parsed = _readFrames(file, version);
      if (parsed == null) return null;
      frames = parsed;
      audioStart = total;
    }
    final kept = [
      for (final f in frames)
        if (!_isLyricsFrame(f)) f,
    ];
    final fresh = buildFrames(lyrics, version);
    var bodyLength = 0;
    for (final f in [...kept, ...fresh]) {
      bodyLength += f.length;
    }
    final out = BytesBuilder(copy: false);
    final header = Uint8List(10);
    header.setRange(0, 3, const [0x49, 0x44, 0x33]);
    header[3] = version;
    header[4] = 0;
    header[5] = 0;
    _synchsafeEncode(bodyLength, header, 6);
    out.add(header);
    for (final f in kept) {
      out.add(f);
    }
    for (final f in fresh) {
      out.add(f);
    }
    out.add(Uint8List.sublistView(file, audioStart));
    return out.takeBytes();
  }

  static bool _isLyricsFrame(Uint8List frame) {
    final id = String.fromCharCodes(frame, 0, 4);
    return id == 'USLT' || id == 'SYLT';
  }

  /// Every frame of the tag as raw bytes (header included), padding dropped.
  static List<Uint8List>? _readFrames(Uint8List file, int version) {
    final flags = file[5];
    var body = Uint8List.sublistView(file, 10, 10 + _synchsafeDecode(file, 6));
    if (flags & 0x80 != 0) body = _deUnsync(body);
    var pos = 0;
    if (flags & 0x40 != 0) {
      // Extended header: dropped, the rewritten tag does not set the flag.
      if (body.length < 4) return null;
      final bd = ByteData.sublistView(body);
      final size = version == 4
          ? _synchsafeDecode(body, 0)
          : bd.getUint32(0) + 4;
      if (size < 4 || size > body.length) return null;
      pos = size;
    }
    final frames = <Uint8List>[];
    while (pos + 10 <= body.length) {
      if (body[pos] == 0) break; // padding
      final id = String.fromCharCodes(body, pos, pos + 4);
      if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(id)) return null;
      final size = version == 4
          ? _synchsafeDecode(body, pos + 4)
          : ByteData.sublistView(body).getUint32(pos + 4);
      if (size < 0 || pos + 10 + size > body.length) return null;
      final frame = Uint8List.fromList(body.sublist(pos, pos + 10 + size));
      // A tag-level unsync was undone above; v2.3 frames were then written
      // plain, so no per-frame handling is needed.
      frames.add(frame);
      pos += 10 + size;
    }
    return frames;
  }

  static Uint8List _deUnsync(Uint8List b) {
    final out = BytesBuilder();
    for (var i = 0; i < b.length; i++) {
      out.addByte(b[i]);
      if (b[i] == 0xFF && i + 1 < b.length && b[i + 1] == 0) i++;
    }
    return out.takeBytes();
  }

  /// The USLT frame, plus SYLT when the lyrics are timed.
  static List<Uint8List> buildFrames(TagLyrics lyrics, int version) {
    final text = lyrics.text!;
    return [
      if (lyrics.synced) _sylt(lyrics.lines, version),
      _uslt(text, version),
    ];
  }

  static Uint8List _frame(String id, Uint8List body, int version) {
    final out = Uint8List(10 + body.length);
    out.setRange(0, 4, id.codeUnits);
    if (version == 4) {
      _synchsafeEncode(body.length, out, 4);
    } else {
      ByteData.sublistView(out).setUint32(4, body.length);
    }
    out.setRange(10, out.length, body);
    return out;
  }

  /// Text encoding byte: UTF-8 (3) in v2.4, UTF-16 with BOM (1) in v2.3.
  static int _encodingByte(int version) => version == 4 ? 3 : 1;

  /// [s] in the tag's encoding without terminator.
  static List<int> _encode(String s, int version) {
    if (version == 4) return utf8.encode(s);
    final out = <int>[0xFF, 0xFE]; // BOM, little endian
    for (final u in s.codeUnits) {
      out.add(u & 0xFF);
      out.add(u >> 8);
    }
    return out;
  }

  static List<int> _terminator(int version) =>
      version == 4 ? const [0] : const [0, 0];

  static const List<int> _lang = [0x58, 0x58, 0x58]; // "XXX": unknown

  static Uint8List _uslt(String text, int version) {
    final b = BytesBuilder()
      ..addByte(_encodingByte(version))
      ..add(_lang)
      ..add(_encode('', version)) // empty content descriptor
      ..add(_terminator(version))
      ..add(_encode(text, version));
    return _frame('USLT', b.takeBytes(), version);
  }

  static Uint8List _sylt(List<LyricLine> lines, int version) {
    final b = BytesBuilder()
      ..addByte(_encodingByte(version))
      ..add(_lang)
      ..addByte(2) // timestamps in milliseconds
      ..addByte(1) // content type: lyrics
      ..add(_encode('', version))
      ..add(_terminator(version));
    for (final l in lines) {
      b
        ..add(_encode(l.text, version))
        ..add(_terminator(version));
      final ms = Uint8List(4);
      ByteData.sublistView(ms).setUint32(0, l.time.inMilliseconds);
      b.add(ms);
    }
    return _frame('SYLT', b.takeBytes(), version);
  }

  /// Parses a USLT or SYLT frame body back (used by tests).
  static String decodeText(
    Uint8List body,
    int start,
    int encoding, {
    required int end,
  }) {
    final bytes = body.sublist(start, end);
    switch (encoding) {
      case 0:
        return latin1.decode(bytes);
      case 3:
        return utf8.decode(bytes);
      default:
        var o = 0;
        var big = false;
        if (bytes.length >= 2) {
          if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
            o = 2;
          } else if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            o = 2;
            big = true;
          }
        }
        final units = <int>[];
        for (var i = o; i + 1 < bytes.length; i += 2) {
          units.add(
            big
                ? (bytes[i] << 8) | bytes[i + 1]
                : bytes[i] | (bytes[i + 1] << 8),
          );
        }
        return String.fromCharCodes(units);
    }
  }
}

/// FLAC: sets the LYRICS Vorbis comment, keeping all other comments and
/// metadata blocks.
class FlacLyrics {
  FlacLyrics._();

  /// The file with LYRICS replaced, or null when it is not a readable FLAC.
  static Uint8List? apply(Uint8List file, TagLyrics lyrics) {
    var start = Id3Lyrics.tagLength(file) ?? 0;
    if (start + 4 > file.length) return null;
    if (String.fromCharCodes(file, start, start + 4) != 'fLaC') return null;
    final audioHeaderEnd = start + 4;
    var pos = audioHeaderEnd;
    final blocks = <({int type, Uint8List data})>[];
    var last = false;
    while (!last) {
      if (pos + 4 > file.length) return null;
      last = file[pos] & 0x80 != 0;
      final type = file[pos] & 0x7F;
      final len = (file[pos + 1] << 16) | (file[pos + 2] << 8) | file[pos + 3];
      if (type == 127 || pos + 4 + len > file.length) return null;
      blocks.add((
        type: type,
        data: Uint8List.fromList(file.sublist(pos + 4, pos + 4 + len)),
      ));
      pos += 4 + len;
    }
    if (blocks.isEmpty || blocks.first.type != 0) return null; // STREAMINFO

    final index = blocks.indexWhere((b) => b.type == 4);
    var comment = index >= 0
        ? _parseComment(blocks[index].data)
        : (vendor: 'tg_music', fields: <String>[]);
    if (comment == null) return null;
    final fields = [
      for (final f in comment.fields)
        if (!_isLyricsField(f)) f,
      'LYRICS=${lyrics.text}',
    ];
    final newBlock = (type: 4, data: _buildComment(comment.vendor, fields));
    if (newBlock.data.length > 0xFFFFFF) return null;
    if (index >= 0) {
      blocks[index] = newBlock;
    } else {
      blocks.insert(1, newBlock);
    }

    final out = BytesBuilder(copy: false)
      ..add(Uint8List.sublistView(file, 0, audioHeaderEnd));
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      final h = Uint8List(4);
      h[0] = b.type | (i == blocks.length - 1 ? 0x80 : 0);
      h[1] = (b.data.length >> 16) & 0xFF;
      h[2] = (b.data.length >> 8) & 0xFF;
      h[3] = b.data.length & 0xFF;
      out
        ..add(h)
        ..add(b.data);
    }
    out.add(Uint8List.sublistView(file, pos));
    return out.takeBytes();
  }

  static bool _isLyricsField(String f) {
    final eq = f.indexOf('=');
    if (eq < 0) return false;
    final key = f.substring(0, eq).toUpperCase();
    return key == 'LYRICS';
  }

  static ({String vendor, List<String> fields})? parseComment(Uint8List d) =>
      _parseComment(d);

  static ({String vendor, List<String> fields})? _parseComment(Uint8List d) {
    final bd = ByteData.sublistView(d);
    if (d.length < 8) return null;
    var o = 0;
    final vlen = bd.getUint32(o, Endian.little);
    o += 4;
    if (o + vlen + 4 > d.length) return null;
    final vendor = utf8.decode(d.sublist(o, o + vlen), allowMalformed: true);
    o += vlen;
    final n = bd.getUint32(o, Endian.little);
    o += 4;
    final fields = <String>[];
    for (var i = 0; i < n; i++) {
      if (o + 4 > d.length) return null;
      final l = bd.getUint32(o, Endian.little);
      o += 4;
      if (o + l > d.length) return null;
      fields.add(utf8.decode(d.sublist(o, o + l), allowMalformed: true));
      o += l;
    }
    return (vendor: vendor, fields: fields);
  }

  static Uint8List _buildComment(String vendor, List<String> fields) {
    final b = BytesBuilder();
    void u32(int v) {
      final t = Uint8List(4);
      ByteData.sublistView(t).setUint32(0, v, Endian.little);
      b.add(t);
    }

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
}
