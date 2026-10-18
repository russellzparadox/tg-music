import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/state/favorite_providers.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/state/ui_providers.dart';

import 'gesture_test_support.dart';

class _SlowRepo extends Fake implements LibraryRepository {
  Completer<void> gate = Completer<void>();
  bool fail = false;
  int writes = 0;
  bool stored = false;
  final _fav = StreamController<void>.broadcast();

  @override
  Stream<void> get favoriteChanges => _fav.stream;

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<void> setFavorite(String trackId, bool favorite) async {
    writes++;
    await gate.future;
    if (fail) throw StateError('disk full');
    stored = favorite;
    _fav.add(null);
  }

  @override
  Future<Track?> trackById(String id) async =>
      sampleTrack.copyWith(favorite: stored);
}

void main() {
  Object? result;

  Future<_SlowRepo> pump(WidgetTester tester) async {
    final repo = _SlowRepo();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          libraryVersionProvider.overrideWith((ref) => Stream.value(0)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              final track =
                  ref.watch(trackByIdProvider(sampleTrack.id)).value ??
                  sampleTrack;
              return IconButton(
                icon: Icon(
                  isFavoriteNow(ref, track)
                      ? Icons.favorite
                      : Icons.favorite_border,
                ),
                onPressed: () async =>
                    result = await toggleFavoriteWidget(ref, track),
              );
            },
          ),
        ),
      ),
    );
    return repo;
  }

  testWidgets('heart flips on tap, before the database answers', (
    tester,
  ) async {
    final repo = await pump(tester);
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(repo.writes, 1);

    repo.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(result, isNull);
  });

  testWidgets('failed write reverts the heart and reports the error', (
    tester,
  ) async {
    final repo = await pump(tester);
    repo.fail = true;
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    expect(find.byIcon(Icons.favorite), findsOneWidget);

    repo.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);
    expect(result, isA<StateError>());
  });
}
