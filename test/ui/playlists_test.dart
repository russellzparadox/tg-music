import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/data/playlist_dao.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/state/playlist_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';
import 'package:tg_music/telegram/download_service.dart';
import 'package:tg_music/ui/screens/playlists_tab.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/add_to_playlist_sheet.dart';

final _song = Track(
  id: '1_7',
  chatId: 1,
  messageId: 7,
  fileId: 70,
  remoteUniqueId: 'ru_1_7',
  title: 'Fake Song',
  artist: 'Fake Artist',
  album: 'Fake Album',
  duration: const Duration(minutes: 3),
  fileSize: 1024,
  mimeType: 'audio/mpeg',
  fileName: 'fake.mp3',
  dateAdded: DateTime(2024),
);

/// In-memory stand-in for the DAO so widget tests never touch sqflite.
class _FakeDao implements PlaylistDao {
  _FakeDao(this.playlists_);

  final List<Playlist> playlists_;
  final Map<int, List<String>> members = {};

  @override
  LibraryRepository get repo => throw UnimplementedError();

  @override
  Future<List<Playlist>> playlists() async => playlists_;

  @override
  Future<Playlist> create(String name) async {
    final p = Playlist(
      id: playlists_.length + 1,
      name: name,
      trackCount: 0,
      updatedAt: DateTime(2024),
    );
    playlists_.add(p);
    return p;
  }

  @override
  Future<int> addTracks(int playlistId, List<String> trackIds) async {
    final list = members.putIfAbsent(playlistId, () => []);
    final added = trackIds.where((id) => !list.contains(id)).toList();
    list.addAll(added);
    return added.length;
  }

  @override
  Future<Set<int>> playlistsContaining(String trackId) async => {
    for (final e in members.entries)
      if (e.value.contains(trackId)) e.key,
  };

  @override
  Future<List<Track>> tracks(int playlistId) async => const [];

  @override
  Future<void> rename(int id, String name) async {}

  @override
  Future<void> delete(int id) async {}

  @override
  Future<void> removeTrack(int playlistId, String trackId) async {}

  @override
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {}
}

List<Override> _overrides(_FakeDao dao) => [
  playlistDaoProvider.overrideWithValue(dao),
  libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
  playerStateProvider.overrideWithValue(const PlayerSnapshot()),
  activeDownloadProvider.overrideWithValue(null),
  downloadsByFileProvider.overrideWith(_NoDownloads.new),
];

Widget _app(_FakeDao dao, Widget home) => ProviderScope(
  overrides: _overrides(dao),
  child: MaterialApp(
    theme: AppTheme.build(AppTheme.fallbackScheme(Brightness.light)),
    home: home,
  ),
);

void main() {
  testWidgets('Playlists tab shows the empty state with a create action', (
    tester,
  ) async {
    final dao = _FakeDao([]);
    await tester.pumpWidget(_app(dao, const Scaffold(body: PlaylistsTab())));
    await tester.pumpAndSettle();

    expect(find.text('No playlists yet'), findsOneWidget);
    expect(find.text('Create one to group songs your way.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'New playlist'), findsOneWidget);
  });

  testWidgets('add sheet adds the song to a playlist and reports it', (
    tester,
  ) async {
    final dao = _FakeDao([
      Playlist(
        id: 1,
        name: 'Road Trip',
        trackCount: 0,
        updatedAt: DateTime(2024),
      ),
    ]);
    await tester.pumpWidget(
      _app(
        dao,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: FilledButton(
                onPressed: () => showAddToPlaylistSheet(context, ref, [_song]),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);

    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();

    expect(find.text('Added to Road Trip'), findsOneWidget);
    expect(dao.members[1], [_song.id]);
  });

  testWidgets('add sheet says Already in when the song is present', (
    tester,
  ) async {
    final dao = _FakeDao([
      Playlist(
        id: 1,
        name: 'Road Trip',
        trackCount: 1,
        updatedAt: DateTime(2024),
      ),
    ])..members[1] = [_song.id];
    await tester.pumpWidget(
      _app(
        dao,
        Scaffold(
          body: Consumer(
            builder: (context, ref, _) => Center(
              child: FilledButton(
                onPressed: () => showAddToPlaylistSheet(context, ref, [_song]),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();

    expect(find.text('Already in Road Trip'), findsOneWidget);
    expect(dao.members[1], [_song.id]);
  });
}

class _NoDownloads extends DownloadsByFile {
  @override
  Map<int, DownloadProgress> build() => const {};
}
