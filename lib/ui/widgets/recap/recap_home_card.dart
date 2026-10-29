import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/recap_dao.dart';
import '../../../state/recap_providers.dart';
import '../../screens/recap_screen.dart';
import '../../theme/expressive_shapes.dart';
import 'recap_helpers.dart';

/// Home card that opens the recap of the year just ended (current year in
/// December, last year in January). Shows nothing when that year has no plays.
/// Home only builds it in the recap season, see [isRecapSeason].
class RecapHomeCard extends ConsumerWidget {
  const RecapHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = recapCardYear(DateTime.now());
    final years = ref.watch(recapYearsProvider).value ?? const <int>[];
    if (!years.contains(year)) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = scheme.onSecondaryContainer;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(Corners.xl),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            ref.read(recapPeriodProvider.notifier).set(RecapPeriod.year(year));
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => const RecapScreen(),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Icon(Icons.auto_awesome, size: 32, color: fg),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your $year recap is ready',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        'Your minutes, top songs, artists and more',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: fg.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Directionality.of(context) == TextDirection.rtl
                      ? Icons.chevron_left
                      : Icons.chevron_right,
                  color: fg,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
