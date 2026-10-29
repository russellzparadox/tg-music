import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tg_music/share/share_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(ShareService.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('share_service_test');
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
  });

  ShareService service() =>
      ShareService(tempDirPath: () async => tempRoot.path);

  test('appShareUrl is the release page https link', () {
    expect(appShareUrl, startsWith('https://'));
    expect(appShareUrl, endsWith('/releases/latest'));
  });

  group('shareDirectory', () {
    test('is cache/share, created on first use', () async {
      final dir = await service().shareDirectory();

      expect(dir.path, p.join(tempRoot.path, 'share'));
      expect(dir.existsSync(), isTrue);
    });

    test('is safe to ask for twice', () async {
      final first = await service().shareDirectory();
      final second = await service().shareDirectory();

      expect(second.path, first.path);
    });
  });

  group('shareFile', () {
    test('sends path, mime, caption and target flag', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });

      final ok = await service().shareFile(
        path: '/cache/share/card.png',
        mimeType: 'image/png',
        text: 'caption',
        preferTelegram: true,
      );

      expect(ok, isTrue);
      expect(calls.single.method, 'shareFile');
      expect(calls.single.arguments, {
        'path': '/cache/share/card.png',
        'mime': 'image/png',
        'text': 'caption',
        'preferTelegram': true,
      });
    });

    test('defaults to the chooser with no caption', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return true;
      });

      await service().shareFile(path: '/x.mp4', mimeType: 'video/mp4');

      expect(sent!.arguments, {
        'path': '/x.mp4',
        'mime': 'video/mp4',
        'text': null,
        'preferTelegram': false,
      });
    });

    test('answers false when the native side refuses the file', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            throw PlatformException(code: 'NOT_SHAREABLE', message: 'outside'),
      );

      expect(
        await service().shareFile(path: '/etc/x', mimeType: 'image/png'),
        isFalse,
      );
    });

    test('answers false when the native side says nothing opened', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => null);

      expect(
        await service().shareFile(path: '/x', mimeType: 'image/png'),
        isFalse,
      );
    });
  });

  group('shareText', () {
    test('sends the text and target flag', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return true;
      });

      final ok = await service().shareText('hello', preferTelegram: true);

      expect(ok, isTrue);
      expect(sent!.method, 'shareText');
      expect(sent!.arguments, {'text': 'hello', 'preferTelegram': true});
    });

    test('keeps Persian text intact', () async {
      const persian = 'آهنگ جدید: «نام آهنگ» (۱۴۰۵)';
      MethodCall? sent;
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent = call;
        return true;
      });

      await service().shareText(persian);

      expect((sent!.arguments as Map)['text'], persian);
    });

    test('is a no-op answering false without a native handler', () async {
      expect(await service().shareText('hi'), isFalse);
    });

    test('swallows native errors', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'boom'),
      );

      expect(await service().shareText('hi'), isFalse);
    });
  });
}
