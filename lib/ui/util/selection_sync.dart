import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/selection_providers.dart';

/// Keeps the selection's notion of "visible" in step with the list on screen,
/// so Select all and pruning follow the list the user sees (filters, library
/// changes). Runs after the frame, never during build, and does nothing when
/// the ids already match, so the rebuild it causes cannot loop.
void syncSelectionVisible(
  BuildContext context,
  WidgetRef ref,
  List<Track> list,
) {
  final before = ref.read(selectionProvider);
  if (!before.active || _sameIds(before.visible, list)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    final now = ref.read(selectionProvider);
    if (!now.active || _sameIds(now.visible, list)) return;
    ref.read(selectionProvider.notifier).updateVisible(list);
  });
}

bool _sameIds(List<Track> a, List<Track> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id) return false;
  }
  return true;
}
