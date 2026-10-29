import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/smart_playlist.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/smart_playlist_providers.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late LibraryRepository repo;
  late ProviderContainer container;

  setUp(() async {
    repo = await LibraryRepository.open(path: inMemoryDatabasePath);
    container = ProviderContainer(
      overrides: [repositoryProvider.overrideWithValue(repo)],
    );
  });

  tearDown(() async {
    container.dispose();
    await repo.close();
  });

  test('the list starts with the built-ins, then saved playlists', () async {
    await container
        .read(smartPlaylistDaoProvider)
        .create(const SmartPlaylist(name: 'Mine'));
    final list = await container.read(smartPlaylistsProvider.future);
    expect(list.take(4).map((p) => p.builtinKey), [
      'most_played',
      'recently_added',
      'not_played_month',
      'liked_rarely_played',
    ]);
    expect(list.last.name, 'Mine');
    expect(list, hasLength(5));
  });

  test('the tracks provider resolves a playlist value', () async {
    const playlist = SmartPlaylist(
      name: 'Empty',
      rules: [SmartLikedRule(liked: true)],
    );
    final tracks = await container.read(
      smartPlaylistTracksProvider(playlist).future,
    );
    expect(tracks, isEmpty);
  });
}
