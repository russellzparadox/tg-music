import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../state/ui_providers.dart';
import 'meta_service.dart';
import 'meta_sources.dart';

final metadataClientProvider = Provider<MetadataClient>((ref) => MetadataClient());

final metaServiceProvider = Provider<MetaService>((ref) {
  final repo = ref.watch(repositoryProvider);
  return MetaService(
    repo: repo,
    client: ref.watch(metadataClientProvider),
    onChanged: (before, after) async {
      final player = ref.read(playerServiceProvider);
      final rows = await player.refreshTrackInfo(
        after,
        load: (id) => repo.trackById(id),
      );
      // A new cover has a new file name, but evict the old and new paths so a
      // cached image never shows the old picture. Siblings share the cover.
      final paths = {before.coverPath, for (final r in rows) r.coverPath};
      for (final path in paths) {
        if (path != null && path.isNotEmpty) {
          PaintingBinding.instance.imageCache.evict(FileImage(File(path)));
        }
      }
      for (final r in rows) {
        ref.invalidate(trackByIdProvider(r.id));
      }
      ref.invalidate(libraryTracksProvider);
      ref.invalidate(groupListProvider);
    },
  );
});
