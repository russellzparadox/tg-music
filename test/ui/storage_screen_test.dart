import 'package:flutter/material.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/telegram_connection_providers.dart';

import '../support/telegram_fixtures.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/storage/cache_manager.dart';
import 'package:tg_music/telegram/td_client.dart';

import 'package:tg_music/ui/screens/storage_screen.dart';
import 'package:tg_music/ui/util/format.dart';

const _gb = 1024 * 1024 * 1024;

class _FakeTd extends Fake implements TdClient {}

class _FakeRepo extends Fake implements LibraryRepository {}

class _FakePlayer extends Fake implements PlayerService {
  @override
  PlayerSnapshot get snapshot => const PlayerSnapshot();
}

/// Keeps the limit in memory and records clears instead of touching disk.
class _RecordingCache extends CacheManager {
  _RecordingCache(SharedPreferences prefs)
    : super(_FakeTd(), _FakeRepo(), prefs, _FakePlayer());

  int _max = 0;
  bool clearedAll = false;

  @override
  int get maxBytes => _max;

  @override
  Future<void> setMaxBytes(int bytes) async => _max = bytes;

  @override
  Future<int> clearAll() async {
    clearedAll = true;
    return 1234;
  }
}

Future<void> _pump(
  WidgetTester tester, {
  required CacheStats stats,
  required _RecordingCache cache,
  int? tdlibBytes = 42,
}) async {
  // Tall enough that the whole list is built, so buttons can be found.
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        telegramEnabledProvider.overrideWith(TelegramOn.new),
        telegramConnectionProvider.overrideWith(TelegramConnected.new),
        cacheManagerProvider.overrideWithValue(cache),
        cacheStatsProvider.overrideWith((ref) async => stats),
        tdlibCacheBytesProvider.overrideWith((ref) async => tdlibBytes),
        sourceChatsProvider.overrideWith(
          (ref) async => const [
            SourceChat(chatId: 1, title: 'Chat One', trackCount: 2),
          ],
        ),
      ],
      child: const MaterialApp(home: StorageScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('formatBytes', () {
    test('uses one decimal below 10 of a unit', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(24 * 1024 * 1024), '24 MB');
      expect(formatBytes((1.4 * _gb).round()), '1.4 GB');
      expect(formatBytes(12 * _gb), '12 GB');
    });
  });

  testWidgets('shows the empty state when nothing is downloaded', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await _pump(
      tester,
      stats: const CacheStats(0, 0, {}),
      cache: _RecordingCache(prefs),
    );
    expect(find.text('Nothing downloaded'), findsOneWidget);
    expect(find.text('Clear all downloads'), findsNothing);
  });

  testWidgets('limit sheet persists the chosen limit', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final cache = _RecordingCache(prefs);
    await _pump(
      tester,
      stats: const CacheStats(2 * _gb, 3, {1: 2 * _gb}, countByChat: {1: 3}),
      cache: cache,
    );
    expect(find.text('Unlimited'), findsOneWidget);

    await tester.tap(find.widgetWithText(ListTile, 'Cache limit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 GB'));
    await tester.pumpAndSettle();

    expect(cache.maxBytes, _gb);
    expect(find.text('1 GB'), findsOneWidget);
    expect(find.text('of 1 GB limit'), findsOneWidget);
  });

  testWidgets('clear all asks first, then clears and reports bytes freed', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cache = _RecordingCache(prefs);
    await _pump(
      tester,
      stats: const CacheStats(1024, 2, {1: 1024}, countByChat: {1: 2}),
      cache: cache,
    );
    expect(find.text('Chat One'), findsOneWidget);
    expect(find.text('2 songs, 1.0 KB'), findsOneWidget);

    await tester.tap(find.text('Clear all downloads'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all downloads?'), findsOneWidget);
    expect(cache.clearedAll, isFalse);

    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pumpAndSettle();

    expect(cache.clearedAll, isTrue);
    expect(find.text('Freed 1.2 KB'), findsOneWidget);
  });
}
