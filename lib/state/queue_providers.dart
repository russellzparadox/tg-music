import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/queue_persistence.dart';
import '../player/queue_store.dart';
import 'providers.dart';
import 'storage_providers.dart';

// Package C owns the bodies; P0a provides the final names.

final queueStoreProvider = Provider<QueueStore>(
    (ref) => QueueStore(ref.watch(sharedPreferencesProvider)));

final queuePersistenceProvider = Provider<QueuePersistence>((ref) =>
    QueuePersistence(
      player: ref.watch(playerServiceProvider),
      store: ref.watch(queueStoreProvider),
      repo: ref.watch(repositoryProvider),
    ));
