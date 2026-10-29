import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/share/clip_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const method = MethodChannel(ClipService.methodChannelName);
  const events = EventChannel(ClipService.progressChannelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(method, null);
    messenger.setMockStreamHandler(events, null);
  });

  Future<String> encodeSample(ClipService service) => service.encode(
    audioPath: '/songs/a.mp3',
    startMs: 42000,
    durationMs: 15000,
    backgroundPng: '/cache/bg.png',
    lyrics: const [
      ClipLyricLine(timeMs: 41000, text: 'before'),
      ClipLyricLine(timeMs: 43000, text: 'سلام'),
    ],
    title: 'Song',
    artist: 'Artist',
    outPath: '/cache/clip.mp4',
  );

  group('encode', () {
    test('sends every argument and returns the output path', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(method, (call) async {
        seen = call;
        return '/cache/clip.mp4';
      });

      final path = await encodeSample(ClipService());

      expect(path, '/cache/clip.mp4');
      expect(seen!.method, 'encode');
      expect(seen!.arguments, {
        'audioPath': '/songs/a.mp3',
        'startMs': 42000,
        'durationMs': 15000,
        'backgroundPng': '/cache/bg.png',
        'lyrics': [
          {'timeMs': 41000, 'text': 'before'},
          {'timeMs': 43000, 'text': 'سلام'},
        ],
        'title': 'Song',
        'artist': 'Artist',
        'outPath': '/cache/clip.mp4',
        'style': {
          'textArgb': 0xFFFFFFFF,
          'dimArgb': 0x99FFFFFF,
          'align': 'center',
          'textScale': 1.0,
        },
      });
    });

    test('sends the default text style when none is given', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(method, (call) async {
        seen = call;
        return '/cache/clip.mp4';
      });

      await encodeSample(ClipService());

      expect((seen!.arguments as Map)['style'], const ClipTextStyle().toMap());
    });

    test('sends a custom text style, keeping ARGB values above 2^31', () async {
      MethodCall? seen;
      messenger.setMockMethodCallHandler(method, (call) async {
        seen = call;
        return '/cache/clip.mp4';
      });

      await ClipService().encode(
        audioPath: '/songs/a.mp3',
        startMs: 0,
        durationMs: 15000,
        backgroundPng: '/cache/bg.png',
        lyrics: const [],
        title: 'Song',
        artist: 'Artist',
        outPath: '/cache/clip.mp4',
        style: const ClipTextStyle(
          textArgb: 0xFFFF0000,
          dimArgb: 0x66123456,
          align: ClipTextAlign.start,
          textScale: 1.25,
        ),
      );

      expect((seen!.arguments as Map)['style'], {
        'textArgb': 0xFFFF0000,
        'dimArgb': 0x66123456,
        'align': 'start',
        'textScale': 1.25,
      });
    });

    test('accepts a 60 second clip', () async {
      messenger.setMockMethodCallHandler(
        method,
        (call) async => '/cache/clip.mp4',
      );

      final path = await ClipService().encode(
        audioPath: '/songs/a.mp3',
        startMs: 0,
        durationMs: ClipService.maxDurationMs,
        backgroundPng: '/cache/bg.png',
        lyrics: const [],
        title: 'Song',
        artist: 'Artist',
        outPath: '/cache/clip.mp4',
      );

      expect(path, '/cache/clip.mp4');
    });

    test(
      'refuses a clip longer than 60 seconds before calling native',
      () async {
        var calls = 0;
        messenger.setMockMethodCallHandler(method, (call) async {
          calls++;
          return '/cache/clip.mp4';
        });

        await expectLater(
          ClipService().encode(
            audioPath: '/songs/a.mp3',
            startMs: 0,
            durationMs: ClipService.maxDurationMs + 1,
            backgroundPng: '/cache/bg.png',
            lyrics: const [],
            title: 'Song',
            artist: 'Artist',
            outPath: '/cache/clip.mp4',
          ),
          throwsA(isA<AssertionError>()),
        );
        expect(calls, 0);
      },
    );

    test('sends an empty lyric list when there are no lyrics', () async {
      Object? lyrics;
      messenger.setMockMethodCallHandler(method, (call) async {
        lyrics = (call.arguments as Map)['lyrics'];
        return '/cache/clip.mp4';
      });

      await ClipService().encode(
        audioPath: '/songs/a.mp3',
        startMs: 0,
        durationMs: 30000,
        backgroundPng: '/cache/bg.png',
        lyrics: const [],
        title: 'Song',
        artist: 'Artist',
        outPath: '/cache/clip.mp4',
      );

      expect(lyrics, isEmpty);
    });

    test('maps CANCELLED to ClipCancelledException', () async {
      messenger.setMockMethodCallHandler(
        method,
        (call) async =>
            throw PlatformException(code: 'CANCELLED', message: 'stopped'),
      );

      await expectLater(
        encodeSample(ClipService()),
        throwsA(isA<ClipCancelledException>()),
      );
    });

    test('maps other native errors to ClipException with the code', () async {
      messenger.setMockMethodCallHandler(
        method,
        (call) async => throw PlatformException(
          code: 'ENCODE_FAILED',
          message: 'no video track',
        ),
      );

      final error = await encodeSample(ClipService())
          .then<Object?>((_) => null, onError: (Object e) => e);

      expect(error, isA<ClipException>());
      final clip = error! as ClipException;
      expect(clip.code, 'ENCODE_FAILED');
      expect(clip.message, 'no video track');
    });

    test('a null answer is an ENCODE_FAILED ClipException', () async {
      messenger.setMockMethodCallHandler(method, (call) async => null);

      final error = await encodeSample(ClipService())
          .then<Object?>((_) => null, onError: (Object e) => e);

      expect(error, isA<ClipException>());
      expect((error! as ClipException).code, 'ENCODE_FAILED');
    });
  });

  group('cancel', () {
    test('invokes cancel on the native side', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(method, (call) async {
        if (call.method == 'cancel') calls++;
        return null;
      });

      await ClipService().cancel();

      expect(calls, 1);
    });

    test('is a no-op without a native handler', () async {
      messenger.setMockMethodCallHandler(method, null);
      await expectLater(ClipService().cancel(), completes);
    });
  });

  group('progress', () {
    test('turns numbers into doubles and ignores other events', () async {
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (arguments, sink) {
            sink.success(0);
            sink.success(0.25);
            sink.success('not a number');
            sink.success(1.0);
            sink.endOfStream();
          },
        ),
      );

      final values = await ClipService().progress.toList();

      expect(values, [0.0, 0.25, 1.0]);
    });

    test('swallows a native error and ends without values', () async {
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (arguments, sink) {
            sink.error(code: 'NO_NATIVE', message: 'no native side');
            sink.endOfStream();
          },
        ),
      );

      final values = await ClipService().progress.toList();

      expect(values, isEmpty);
    });
  });

  test('clipServiceProvider gives a ClipService', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(clipServiceProvider), isA<ClipService>());
  });
}
