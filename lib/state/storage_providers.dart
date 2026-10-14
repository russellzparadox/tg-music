import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/cache_manager.dart';
import 'providers.dart';

/// Overridden in main() with the instance loaded at startup.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(),
);

final cacheManagerProvider = Provider<CacheManager>(
  (ref) => CacheManager(
    ref.watch(tdClientProvider),
    ref.watch(repositoryProvider),
    ref.watch(sharedPreferencesProvider),
    ref.watch(playerServiceProvider),
  ),
);

final cacheStatsProvider = FutureProvider<CacheStats>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(cacheManagerProvider).stats();
});
