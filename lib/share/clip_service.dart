import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One lyric line of a clip. [timeMs] is the song time, not the clip time.
class ClipLyricLine {
  const ClipLyricLine({required this.timeMs, required this.text});

  final int timeMs;
  final String text;

  Map<String, Object> toMap() => {'timeMs': timeMs, 'text': text};
}

/// Horizontal placement of the lyric lines.
enum ClipTextAlign { center, start }

/// How the lyric lines look in a clip. The defaults are white text, dimmed
/// lines at 60 % opacity, centred. [textScale] is clamped to 0.7 .. 1.4 natively.
class ClipTextStyle {
  const ClipTextStyle({
    this.textArgb = 0xFFFFFFFF,
    this.dimArgb = 0x99FFFFFF,
    this.align = ClipTextAlign.center,
    this.textScale = 1.0,
  });

  /// Colour of the current (focus) line, as ARGB.
  final int textArgb;

  /// Colour of the other lines, as ARGB.
  final int dimArgb;
  final ClipTextAlign align;
  final double textScale;

  Map<String, Object> toMap() => {
    'textArgb': textArgb,
    'dimArgb': dimArgb,
    'align': align.name,
    'textScale': textScale,
  };
}

/// The user stopped the clip, or [ClipService.cancel] was called while it ran.
class ClipCancelledException implements Exception {
  const ClipCancelledException();

  @override
  String toString() => 'ClipCancelledException';
}

/// The native encoder failed, or refused the request (code BAD_ARGS, BUSY,
/// ENCODE_FAILED).
class ClipException implements Exception {
  const ClipException(this.code, [this.message]);

  final String code;
  final String? message;

  @override
  String toString() => 'ClipException($code: $message)';
}

/// Makes short MP4 clips with live lyrics and sound through the Kotlin
/// `ClipEncoder` (feature V). Android only: elsewhere [encode] throws a
/// [MissingPluginException] (the caller shows the clip tab only on Android).
class ClipService {
  ClipService({MethodChannel? method, EventChannel? events})
    : _method = method ?? const MethodChannel(methodChannelName),
      _events = events ?? const EventChannel(progressChannelName);

  static const methodChannelName = 'com.amirhosin.tg_music/clip';
  static const progressChannelName = 'com.amirhosin.tg_music/clip_progress';

  final MethodChannel _method;
  final EventChannel _events;

  /// Longest clip the native encoder accepts, in milliseconds.
  static const maxDurationMs = 60000;

  /// Encodes the clip and returns [outPath]. [backgroundPng] must be a
  /// 720x1280 PNG that the caller rendered. [style] sets the lyric look.
  /// Throws [ClipCancelledException] when cancelled and [ClipException] on any
  /// other native failure.
  Future<String> encode({
    required String audioPath,
    required int startMs,
    required int durationMs,
    required String backgroundPng,
    required List<ClipLyricLine> lyrics,
    required String title,
    required String artist,
    required String outPath,
    ClipTextStyle style = const ClipTextStyle(),
  }) async {
    assert(durationMs > 0, 'A clip needs a positive length.');
    assert(
      durationMs <= maxDurationMs,
      'A clip is at most $maxDurationMs ms long.',
    );
    assert(startMs >= 0, 'A clip cannot start before the song.');
    try {
      final path = await _method.invokeMethod<String>('encode', {
        'audioPath': audioPath,
        'startMs': startMs,
        'durationMs': durationMs,
        'backgroundPng': backgroundPng,
        'lyrics': [for (final line in lyrics) line.toMap()],
        'title': title,
        'artist': artist,
        'outPath': outPath,
        'style': style.toMap(),
      });
      if (path == null) {
        throw const ClipException('ENCODE_FAILED', 'No file was written.');
      }
      return path;
    } on PlatformException catch (e) {
      if (e.code == 'CANCELLED') throw const ClipCancelledException();
      throw ClipException(e.code, e.message);
    }
  }

  /// Progress of the running [encode], from 0 to 1. Listen before calling
  /// [encode]. Events are not sent where there is no native side.
  Stream<double> get progress {
    try {
      return _events
          .receiveBroadcastStream()
          .where((e) => e is num)
          .map((e) => (e as num).toDouble())
          .handleError((Object _) {});
    } catch (_) {
      return const Stream<double>.empty();
    }
  }

  /// Stops the running clip. The pending [encode] then throws
  /// [ClipCancelledException]. Never throws.
  Future<void> cancel() async {
    try {
      await _method.invokeMethod<void>('cancel');
    } catch (_) {
      // No native side, or nothing running: nothing to cancel.
    }
  }
}

/// The clip service for the app. Tests override it with a fake.
final clipServiceProvider = Provider<ClipService>((ref) => ClipService());
