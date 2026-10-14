import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Recent song searches shown when the search field is empty. Stub: renders
/// nothing until the search-history package fills it in.
class RecentSearches extends ConsumerWidget {
  const RecentSearches({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const SizedBox.shrink();
  }
}
