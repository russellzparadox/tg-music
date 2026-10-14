import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Stub (P0b): Now Playing sleep control. Wave 2 package C replaces the body
/// so it shows the remaining time while a timer is active.
class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton(
      tooltip: 'Sleep timer',
      icon: const Icon(Icons.bedtime_outlined),
      onPressed: () {},
    );
  }
}
