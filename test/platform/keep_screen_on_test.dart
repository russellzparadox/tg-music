import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/platform/keep_screen_on.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(KeepScreenOn.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('sends the flag as a bool argument', () async {
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setKeepOn');
      sent.add(call.arguments);
      return null;
    });
    await KeepScreenOn().setKeepOn(true);
    await KeepScreenOn().setKeepOn(false);
    expect(sent, [true, false]);
  });

  test('is a no-op without a native handler', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(KeepScreenOn().setKeepOn(true), completes);
  });

  test('swallows native errors', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'boom'),
    );
    await expectLater(KeepScreenOn().setKeepOn(true), completes);
  });
}
