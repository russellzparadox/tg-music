import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widget/widget_actions.dart';
import '../widget/widget_bridge.dart';
import 'appearance_providers.dart';
import 'providers.dart';

/// Constructed and started on first read (see backgroundServicesProvider).
final widgetBridgeProvider = Provider<WidgetBridge>((ref) {
  final repo = ref.watch(repositoryProvider);
  final bridge = WidgetBridge(
    ref.watch(playerServiceProvider),
    favoriteLookup: (id) async => (await repo.trackById(id))?.favorite ?? false,
    libraryChanges: repo.changes,
  );
  void appearance() => bridge.setAppearance(
    style: ref.read(appStyleProvider).name,
    theme: ref.read(themeModeProvider).name,
  );
  ref.listen(appStyleProvider, (_, _) => appearance());
  ref.listen(themeModeProvider, (_, _) => appearance());
  unawaited(bridge.start());
  appearance();
  final actions = WidgetActions(
    ref.watch(playerServiceProvider),
    toggleFavorite: (t) async {
      final fresh = await repo.trackById(t.id);
      await repo.setFavorite(t.id, !(fresh?.favorite ?? t.favorite));
    },
  )..start();
  ref.onDispose(() {
    actions.dispose();
    unawaited(bridge.dispose());
  });
  return bridge;
});
