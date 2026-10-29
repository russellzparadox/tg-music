import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/recap_dao.dart';
import 'providers.dart';

final recapDaoProvider = Provider<RecapDao>(
  (ref) => RecapDao(ref.watch(repositoryProvider)),
);

/// The period the recap screens show. Starts on the last 30 days.
class RecapPeriodNotifier extends Notifier<RecapPeriod> {
  @override
  RecapPeriod build() => const RecapPeriod.last30Days();

  void set(RecapPeriod p) => state = p;
}

final recapPeriodProvider = NotifierProvider<RecapPeriodNotifier, RecapPeriod>(
  RecapPeriodNotifier.new,
);

/// Years with plays, newest first, for the year picker.
final recapYearsProvider = FutureProvider.autoDispose<List<int>>((ref) {
  ref.watch(libraryVersionProvider);
  return ref.watch(recapDaoProvider).availableYears();
});

/// The recap for any period; the screens watch this with a fixed period.
final recapForPeriodProvider = FutureProvider.autoDispose
    .family<Recap, RecapPeriod>((ref, period) {
      ref.watch(libraryVersionProvider);
      return ref.watch(recapDaoProvider).recap(period);
    });

/// The recap for the selected period.
final currentRecapProvider = FutureProvider.autoDispose<Recap>((ref) {
  return ref.watch(
    recapForPeriodProvider(ref.watch(recapPeriodProvider)).future,
  );
});
