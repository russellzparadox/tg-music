import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widget/widget_actions.dart';
import '../widget/widget_bridge.dart';
import 'appearance_providers.dart';
import 'providers.dart';
import 'ui_providers.dart';

/// Constructed and started on first read (see backgroundServicesProvider).
final widgetBridgeProvider = Provider<WidgetBridge>((ref) {
  final repo = ref.watch(repositoryProvider);
  final bridge = WidgetBridge(
    ref.watch(playerServiceProvider),
    favoriteLookup: (id) async => (await repo.trackById(id))?.favorite ?? false,
    libraryChanges: _merge(repo.changes, repo.favoriteChanges),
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
      ref.invalidate(trackByIdProvider(t.id));
    },
  )..start();
  ref.onDispose(() {
    actions.dispose();
    unawaited(bridge.dispose());
  });
  return bridge;
});

/// One broadcast stream of both library and like events, for the widget
/// bridge (it only re-reads one row's flag, so the extra events are cheap).
Stream<void> _merge(Stream<void> a, Stream<void> b) {
  late StreamController<void> c;
  StreamSubscription<void>? sa, sb;
  c = StreamController<void>.broadcast(
    onListen: () {
      sa = a.listen((_) => c.add(null));
      sb = b.listen((_) => c.add(null));
    },
    onCancel: () {
      sa?.cancel();
      sb?.cancel();
    },
  );
  return c.stream;
}
