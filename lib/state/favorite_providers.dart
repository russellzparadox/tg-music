import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../data/library_repository.dart';
import 'providers.dart';
import 'ui_providers.dart';
import 'yt_account_providers.dart';

/// Hearts that were just tapped, by track id, until the database confirms.
/// The UI reads these first so the icon flips on the tap.
final favoriteOverridesProvider =
    NotifierProvider<FavoriteOverrides, Map<String, bool>>(
      FavoriteOverrides.new,
    );

class FavoriteOverrides extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() => const {};

  bool? pending(String id) => state[id];

  void set(String id, bool value) => state = {...state, id: value};

  void clear(String id) {
    if (!state.containsKey(id)) return;
    state = {...state}..remove(id);
  }
}

/// Whether [track] shows as liked right now (pending tap wins over the row).
bool isFavoriteNow(WidgetRef ref, Track track) =>
    ref.watch(favoriteOverridesProvider.select((m) => m[track.id])) ??
    track.favorite;

/// Likes or unlikes with an optimistic flip. Returns null on success, or the
/// error after reverting the flip so the caller can show a snackbar.
Future<Object?> toggleFavoriteWidget(WidgetRef ref, Track track) async {
  // A YouTube song enters the library when it is liked (see YtPlayback).
  if (track.isYoutube) {
    try {
      await ref.read(repositoryProvider).addYoutubeToLibrary(track);
    } catch (e) {
      return e;
    }
  }
  final overrides = ref.read(favoriteOverridesProvider.notifier);
  final next = !(overrides.pending(track.id) ?? track.favorite);
  final error = await _toggle(
    overrides: overrides,
    repo: ref.read(repositoryProvider),
    refresh: () {
      final fresh = trackByIdProvider(track.id);
      ref.invalidate(fresh);
      return ref.read(fresh.future);
    },
    track: track,
  );
  // A like of a YouTube song is also sent to YouTube Music, when signed in
  // and the setting is on (the service checks both). Never blocks the UI.
  if (error == null && track.isYoutube) {
    final videoId = track.id.substring(Track.youtubePrefix.length);
    unawaited(
      ref
          .read(ytAccountServiceProvider)
          .pushLike(videoId, liked: next),
    );
  }
  return error;
}

Future<Object?> _toggle({
  required FavoriteOverrides overrides,
  required LibraryRepository repo,
  required Future<Object?> Function() refresh,
  required Track track,
}) async {
  final next = !(overrides.pending(track.id) ?? track.favorite);
  overrides.set(track.id, next);
  try {
    await repo.setFavorite(track.id, next);
  } catch (e) {
    overrides.clear(track.id);
    return e;
  }
  // Keep the flip until the refreshed row is in, so the icon never blinks back.
  try {
    await refresh();
  } catch (_) {}
  overrides.clear(track.id);
  return null;
}
