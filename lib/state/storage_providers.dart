import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/cache_manager.dart';
import 'providers.dart';

/// Overridden in main() with the instance loaded at startup.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(),
);

/// Enforces the cache limit after library changes (downloads, clears), at most
/// once per 30 s of quiet, and only while a limit is set (feature G).
final cacheManagerProvider = Provider<CacheManager>((ref) {
  final repo = ref.watch(repositoryProvider);
  final cache = CacheManager(
    ref.watch(tdClientProvider),
    repo,
    ref.watch(sharedPreferencesProvider),
    ref.watch(playerServiceProvider),
  );
  Timer? debounce;
  final sub = repo.changes.listen((_) {
    debounce?.cancel();
    debounce = Timer(const Duration(seconds: 30), () {
      if (cache.maxBytes > 0) unawaited(cache.enforceLimit());
    });
  });
  ref.onDispose(() {
    debounce?.cancel();
    unawaited(sub.cancel());
  });
  return cache;
});

final cacheStatsProvider = FutureProvider<CacheStats>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(cacheManagerProvider).stats();
});

/// TDLib's own cache total. Slow, so it is kept apart from [cacheStatsProvider]
/// and does not refresh on library changes. Null when TDLib cannot answer.
final tdlibCacheBytesProvider = FutureProvider<int?>((ref) {
  return ref.watch(cacheManagerProvider).tdlibBytes();
});
