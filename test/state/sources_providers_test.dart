import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/library_query.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/sources_providers.dart';
import 'package:tg_music/state/storage_providers.dart';

Track _telegram(int n) => Track(
  id: Track.makeId(7, n),
  chatId: 7,
  messageId: n,
  fileId: n,
  remoteUniqueId: 'tg_$n',
  title: 'Chat song $n',
  artist: 'Artist',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'chat$n.mp3',
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

Track _device(int n) => Track(
  id: 'dev_$n',
  chatId: LibraryRepository.deviceChatId,
  messageId: 0,
  fileId: 0,
  remoteUniqueId: 'dev_$n',
  title: 'Phone song $n',
  artist: 'Artist',
  duration: const Duration(minutes: 2),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'phone$n.mp3',
  localPath: '/music/phone$n.mp3',
  source: Track.sourceDevice,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

/// Records the Telegram work the switch asks for.
class _RecordingControl implements TelegramControl {
  final calls = <String>[];

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> resume() async => calls.add('resume');
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await repo.close();
  });

  Future<ProviderContainer> container({
    Map<String, Object> prefs = const {},
    _RecordingControl? control,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final p = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(p),
        repositoryProvider.overrideWithValue(repo),
        telegramControlProvider.overrideWithValue(
          control ?? _RecordingControl(),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  group('migration', () {
    test('an existing Telegram library keeps Telegram on', () async {
      await repo.addSourceChat(7, 'Music chat');
      final c = await container();
      final prefs = await SharedPreferences.getInstance();
      await migrateTelegramChoice(prefs, repo);
      expect(prefs.getBool(telegramEnabledKey), isTrue);
      expect(c.read(telegramEnabledProvider), isTrue);
    });

    test('an existing Telegram song alone also keeps Telegram on', () async {
      await repo.upsertTracks([_telegram(1)]);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await migrateTelegramChoice(prefs, repo);
      expect(prefs.getBool(telegramEnabledKey), isTrue);
    });

    test('a fresh install stays unchosen, so Welcome shows', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await migrateTelegramChoice(prefs, repo);
      expect(prefs.getBool(telegramEnabledKey), isNull);
      final c = await container();
      expect(c.read(telegramEnabledProvider), isNull);
      expect(c.read(telegramOnProvider), isFalse);
    });

    test('a choice already made is never changed', () async {
      await repo.addSourceChat(7, 'Music chat');
      SharedPreferences.setMockInitialValues({telegramEnabledKey: false});
      final prefs = await SharedPreferences.getInstance();
      await migrateTelegramChoice(prefs, repo);
      expect(prefs.getBool(telegramEnabledKey), isFalse);
    });
  });

  test('turning Telegram off hides its songs but keeps the rows', () async {
    await repo.upsertTracks([_telegram(1), _telegram(2), _device(3)]);
    final c = await container(prefs: {telegramEnabledKey: true});
    c.read(telegramEnabledProvider);
    repo.setTelegramVisible(true);
    expect(await repo.tracks(const LibraryQuery()), hasLength(3));

    await c.read(telegramEnabledProvider.notifier).set(false);

    final visible = await repo.tracks(const LibraryQuery());
    expect(visible.map((t) => t.source), everyElement(isNot('telegram')));
    expect(visible.map((t) => t.id), ['dev_3']);
    // The rows are still in the database for turning Telegram back on.
    expect(await repo.trackById(_telegram(1).id), isNotNull);
    expect(c.read(telegramOnProvider), isFalse);
  });

  test('turning Telegram back on shows its songs again', () async {
    await repo.upsertTracks([_telegram(1), _device(2)]);
    final c = await container(prefs: {telegramEnabledKey: true});
    await c.read(telegramEnabledProvider.notifier).set(false);
    expect(await repo.tracks(const LibraryQuery()), hasLength(1));

    await c.read(telegramEnabledProvider.notifier).set(true);
    expect(await repo.tracks(const LibraryQuery()), hasLength(2));
  });

  test('turning Telegram off stops its work; on resumes it', () async {
    final control = _RecordingControl();
    final c = await container(
      prefs: {telegramEnabledKey: true},
      control: control,
    );
    final notifier = c.read(telegramEnabledProvider.notifier);

    await notifier.set(false);
    expect(control.calls, ['stop']);
    expect(c.read(telegramEnabledProvider), isFalse);
    final prefs = c.read(sharedPreferencesProvider);
    expect(prefs.getBool(telegramEnabledKey), isFalse);

    await notifier.set(true);
    expect(control.calls, ['stop', 'resume']);
  });

  test('setting the same value again does no Telegram work', () async {
    final control = _RecordingControl();
    final c = await container(
      prefs: {telegramEnabledKey: false},
      control: control,
    );
    await c.read(telegramEnabledProvider.notifier).set(false);
    expect(control.calls, isEmpty);
  });

  test('the filter chats are empty while Telegram is off', () async {
    await repo.addSourceChat(7, 'Music chat');
    final c = await container(prefs: {telegramEnabledKey: false});
    // Reads the Telegram chats without the TDLib client.
    final chats = c.read(filterChatsProvider);
    expect(chats.value, isEmpty);
  });
}
