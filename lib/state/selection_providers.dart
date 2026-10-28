import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';

/// Multi-select state shared by the lists and the top bar. Only one scope
/// (for example 'songs' or 'group') selects at a time.
class SelectionState {
  const SelectionState({this.scope, this.ids = const {}, this.visible = const []});

  /// 'songs' | 'group' ...; null = not selecting.
  final String? scope;

  /// Selected track ids.
  final Set<String> ids;

  /// The list on screen, in display order.
  final List<Track> visible;

  bool get active => scope != null;

  /// Selected tracks, in display order.
  List<Track> get selectedTracks =>
      [for (final t in visible) if (ids.contains(t.id)) t];
}

class SelectionNotifier extends Notifier<SelectionState> {
  @override
  SelectionState build() => const SelectionState();

  /// Starts selecting in [scope]. Another scope's selection is replaced; the
  /// same scope keeps its ids.
  void start(String scope, List<Track> visible, String firstId) {
    final keep = state.scope == scope ? state.ids : const <String>{};
    state = SelectionState(
      scope: scope,
      ids: {...keep, firstId},
      visible: visible,
    );
  }

  /// Adds or removes [id]. Removing the last id leaves selection mode.
  void toggle(String id) {
    if (!state.active) return;
    final next = Set<String>.of(state.ids);
    if (!next.remove(id)) next.add(id);
    if (next.isEmpty) {
      clear();
      return;
    }
    state = SelectionState(scope: state.scope, ids: next, visible: state.visible);
  }

  /// Selects every visible track.
  void selectAll() {
    if (!state.active) return;
    state = SelectionState(
      scope: state.scope,
      ids: {for (final t in state.visible) t.id},
      visible: state.visible,
    );
  }

  /// Unticks everything but stays in selection mode.
  void deselectAll() {
    if (!state.active) return;
    state = SelectionState(
      scope: state.scope,
      ids: const {},
      visible: state.visible,
    );
  }

  /// The library changed: drops selected ids that are no longer visible, and
  /// leaves selection mode when none remain.
  void updateVisible(List<Track> visible) {
    if (!state.active) return;
    final present = {for (final t in visible) t.id};
    final kept = {
      for (final id in state.ids)
        if (present.contains(id)) id,
    };
    if (kept.isEmpty && state.ids.isNotEmpty) {
      clear();
      return;
    }
    state = SelectionState(scope: state.scope, ids: kept, visible: visible);
  }

  void clear() => state = const SelectionState();
}

final selectionProvider =
    NotifierProvider<SelectionNotifier, SelectionState>(SelectionNotifier.new);
