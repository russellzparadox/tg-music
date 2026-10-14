import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/player/stereo_pan.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <double>[];

  setUp(() {
    StereoPan.debugReset();
    calls.clear();
    StereoPan.debugSetSender((v) async => calls.add(v));
  });

  tearDown(StereoPan.debugReset);

  Future<void> advance(WidgetTester tester, Duration d) => tester.pump(d);

  testWidgets('real channel receives setBalance with the double',
      (tester) async {
    StereoPan.debugReset();
    const channel = MethodChannel('com.ryanheise.just_audio.balance');
    final got = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      got.add(call);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    StereoPan.setBalance(0.25);
    await tester.pump(StereoPan.sendInterval);
    expect(got.single.method, 'setBalance');
    expect(got.single.arguments, {'value': 0.25});
  });

  testWidgets('channel call carries the player id when known', (tester) async {
    StereoPan.debugReset();
    const channel = MethodChannel('com.ryanheise.just_audio.balance');
    final got = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      got.add(call);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    StereoPan.mainIdProvider = () => 'abc';
    StereoPan.setBalance(0.5);
    await tester.pump(StereoPan.sendInterval);
    expect(got.single.arguments, {'id': 'abc', 'value': 0.5});
  });

  testWidgets('two channels pan independently', (tester) async {
    final other = <double>[];
    final second = PanChannel()..debugSender = (v) async => other.add(v);
    addTearDown(second.dispose);
    StereoPan.setBalance(-0.5);
    second.setBalance(0.75);
    await advance(tester, StereoPan.sendInterval);
    expect(calls, [-0.5]);
    expect(other, [0.75]);
  });

  testWidgets('first value goes out immediately, burst is throttled with a '
      'trailing send', (tester) async {
    StereoPan.setBalance(0.1);
    await advance(tester, Duration.zero);
    expect(calls, [0.1]);
    StereoPan.setBalance(0.2);
    StereoPan.setBalance(0.3);
    StereoPan.setBalance(0.4);
    await advance(tester, Duration.zero);
    expect(calls, [0.1]);
    await advance(tester, StereoPan.sendInterval);
    expect(calls, [0.1, 0.4]);
    await advance(tester, StereoPan.sendInterval * 2);
    expect(calls, [0.1, 0.4]);
  });

  testWidgets('clamps to -1..1 and skips unchanged values', (tester) async {
    StereoPan.setBalance(-3);
    await advance(tester, Duration.zero);
    expect(calls, [-1.0]);
    await advance(tester, StereoPan.sendInterval);
    StereoPan.setBalance(-1);
    await advance(tester, StereoPan.sendInterval * 2);
    expect(calls, [-1.0]);
  });

  testWidgets('animateTo ramps monotonically and ends on target',
      (tester) async {
    StereoPan.setBalance(1);
    await advance(tester, StereoPan.sendInterval);
    calls.clear();
    var finished = false;
    StereoPan.animateTo(0, const Duration(milliseconds: 350))
        .then((_) => finished = true);
    await advance(tester, const Duration(milliseconds: 400));
    expect(calls.length, greaterThan(5));
    expect(calls.last, 0.0);
    for (var i = 1; i < calls.length; i++) {
      expect(calls[i], lessThanOrEqualTo(calls[i - 1]));
    }
    expect(finished, isTrue);
  });

  testWidgets('setBalance cancels a running animation', (tester) async {
    StereoPan.animateTo(1, const Duration(milliseconds: 320));
    await advance(tester, const Duration(milliseconds: 64));
    StereoPan.setBalance(-0.5);
    calls.clear();
    await advance(tester, const Duration(milliseconds: 400));
    expect(calls.where((v) => v != -0.5), isEmpty);
    expect(StereoPan.value, -0.5);
  });

  testWidgets('disabling recenters and ignores further updates',
      (tester) async {
    StereoPan.setBalance(0.8);
    await advance(tester, StereoPan.sendInterval);
    StereoPan.enabled = false;
    await advance(tester, Duration.zero);
    expect(calls.last, 0.0);
    final n = calls.length;
    StereoPan.setBalance(0.5);
    await advance(tester, StereoPan.sendInterval * 3);
    expect(calls.length, n);
  });

  testWidgets('onDragProgress snaps tiny offsets to centre', (tester) async {
    StereoPan.onDragProgress(0.5);
    await advance(tester, StereoPan.sendInterval);
    StereoPan.onDragProgress(0.004);
    await advance(tester, StereoPan.sendInterval * 2);
    expect(calls.last, 0.0);
  });

  testWidgets('missing plugin is swallowed', (tester) async {
    StereoPan.debugSetChannel(const MethodChannel('nobody.listens'));
    StereoPan.setBalance(0.5);
    await advance(tester, StereoPan.sendInterval * 2);
    expect(tester.takeException(), isNull);
  });
}
