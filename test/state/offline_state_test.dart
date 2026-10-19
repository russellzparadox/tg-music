import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/platform/network_status.dart';
import 'package:tg_music/state/downloaded_only_providers.dart';
import 'package:tg_music/state/home_providers.dart';
import 'package:tg_music/state/network_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sort_filter_providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/state/storage_providers.dart';

/// The phone's connection, scripted: [current] answers once, [changes] is
/// driven by the test.
class _FakeNetwork implements NetworkStatus {
  _FakeNetwork({bool? online}) : answer = online;

  /// What [current] answers; null means no native side.
  bool? answer;
  final _changes = StreamController<bool>.broadcast();

  void push(bool online) => _changes.add(online);

  @override
  Future<bool?> current() async => answer;

  @override
  Stream<bool> get changes => _changes.stream;
}

Future<(ProviderContainer, _FakeNetwork)> _container({
  bool online = true,
  Map<String, Object> prefs = const {},
  TgConnection connection = TgConnection.unknown,
  bool telegramOn = false,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final net = _FakeNetwork(online: online);
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sp),
      // HomeDao only holds the repository; these tests never query it.
      repositoryProvider.overrideWithValue(_NoRepository()),
      networkStatusProvider.overrideWithValue(net),
      telegramEnabledProvider.overrideWith(() => _Enabled(telegramOn)),
      telegramConnectionProvider.overrideWith(() => _Conn(connection)),
    ],
  );
  addTearDown(c.dispose);
  addTearDown(net._changes.close);
  return (c, net);
}

class _NoRepository extends Fake implements LibraryRepository {}

class _Enabled extends TelegramEnabledNotifier {
  _Enabled(this.on);
  final bool on;

  @override
  bool? build() => on;
}

class _Conn extends TelegramConnectionNotifier {
  _Conn(this.value);
  final TgConnection value;

  @override
  TgConnection build() => value;
}

void main() {
  test('offline from the phone alone, with Telegram off', () async {
    final (c, net) = await _container(online: false);
    c.listen(isOfflineProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(isOfflineProvider), isTrue);

    net.push(true);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(isOfflineProvider), isFalse);
  });

  test('no native side (tests, other platforms) counts as online', () async {
    final (c, net) = await _container();
    net.answer = null;
    c.listen(isOfflineProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(networkOnlineProvider), isTrue);
    expect(c.read(isOfflineProvider), isFalse);
  });

  test('TDLib waiting for network counts only while Telegram is on', () async {
    final (off, _) = await _container(
      connection: TgConnection.waitingForNetwork,
    );
    expect(off.read(isOfflineProvider), isFalse, reason: 'Telegram is off');

    final (on, _) = await _container(
      connection: TgConnection.waitingForNetwork,
      telegramOn: true,
    );
    expect(on.read(isOfflineProvider), isTrue);
  });

  test('the Home filter is on while offline and the choice comes back',
      () async {
    final (c, net) = await _container(
      online: true,
      prefs: {downloadedFilterPrefKey('home'): false},
    );
    c.listen(homeDaoProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(c.read(homeDaoProvider).downloadedOnly, isFalse);

    await c.read(homeDownloadedOnlyProvider.notifier).set(true);
    expect(c.read(homeDaoProvider).downloadedOnly, isTrue);

    net.push(false);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(homeDownloadedOnlyProvider), isTrue);
    expect(c.read(homeDaoProvider).downloadedOnly, isTrue);

    // Chosen off, but offline: the filter is on by itself.
    await c.read(homeDownloadedOnlyProvider.notifier).set(false);
    expect(c.read(homeDaoProvider).downloadedOnly, isTrue);

    net.push(true);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(homeDaoProvider).downloadedOnly, isFalse);
  });

  test('the Home choice is saved in preferences', () async {
    final (c, _) = await _container();
    await c.read(homeDownloadedOnlyProvider.notifier).set(true);
    final sp = c.read(sharedPreferencesProvider);
    expect(sp.getBool(downloadedFilterPrefKey('home')), isTrue);
    expect(c.read(homeDownloadedOnlyProvider), isTrue);
  });
}
