import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../telegram/auth_service.dart';
import '../telegram/cover_bulk_loader.dart';
import 'cover_prefs.dart';
import 'telegram_connection_providers.dart';
import 'providers.dart';

/// Loads covers for every song without one. Kept alive for the whole session
/// so a run survives leaving the Settings screen.
final coverBulkLoaderProvider = Provider<CoverBulkLoader>((ref) {
  final loader = CoverBulkLoader(
    tracksWithoutCover: ref.watch(repositoryProvider).tracksWithoutCover,
    thumbnails: ref.watch(thumbnailServiceProvider),
  );
  ref.onDispose(loader.dispose);
  return loader;
});

/// Progress of the bulk load, then every change.
final coverLoadProgressProvider = StreamProvider<CoverLoadProgress>((
  ref,
) async* {
  final loader = ref.watch(coverBulkLoaderProvider);
  yield loader.current;
  yield* loader.progress;
});

/// How many visible songs still have no cover. Recounted on library changes.
final coversMissingProvider = FutureProvider.autoDispose<int>((ref) async {
  ref.watch(libraryVersionProvider);
  final missing = await ref.watch(repositoryProvider).tracksWithoutCover();
  return missing.length;
});

/// Keeps covers loading while "Auto-load covers" is on. Watched by the root
/// gate, which exists only once signed in: it loads once at start, again after
/// each library change (so newly synced songs get covers), and cancels when
/// the switch goes off.
final coverAutoLoaderProvider = Provider<void>((ref) {
  final loader = ref.read(coverBulkLoaderProvider);
  void sync() {
    if (!CoverAutoLoadPrefs.current) {
      loader.cancel();
      return;
    }
    if (ref.read(authStateProvider).value is! AuthReady) return;
    // Offline: nothing is fetched; the loader starts again when it returns.
    if (ref.read(isOfflineProvider)) return;
    unawaited(loader.loadAll());
  }

  sync();
  ref.listen(coverAutoLoadProvider, (_, _) => sync());
  ref.listen(libraryVersionProvider, (_, _) => sync());
  ref.listen(isOfflineProvider, (_, offline) {
    if (!offline) sync();
  });
  ref.onDispose(loader.cancel);
});
