import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/recap_dao.dart';
import '../../share/share_service.dart';
import '../../state/recap_providers.dart';
import '../util/errors.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/message_view.dart';
import '../widgets/recap/recap_helpers.dart';
import '../widgets/recap/recap_pages.dart';
import '../widgets/recap/recap_share_image.dart';

/// The yearly recap as story pages: tap the left or right third, or swipe,
/// to move. Period picker in the header; the summary page shares an image.
class RecapScreen extends ConsumerStatefulWidget {
  const RecapScreen({super.key});

  @override
  ConsumerState<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends ConsumerState<RecapScreen> {
  final _pages = PageController();
  int _page = 0;
  bool _sharing = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _step(int delta, int count) {
    final next = (_page + delta).clamp(0, count - 1);
    if (next == _page || !_pages.hasClients) return;
    _pages.animateToPage(
      next,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _onTap(TapUpDetails d, double width, int count) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final x = d.localPosition.dx / width;
    // In RTL the story runs right to left, so "next" is the left side.
    final nextZone = rtl ? x < 1 / 3 : x > 2 / 3;
    final prevZone = rtl ? x > 2 / 3 : x < 1 / 3;
    if (nextZone) _step(1, count);
    if (prevZone) _step(-1, count);
  }

  Future<void> _share(Recap recap) async {
    if (_sharing) return;
    final messenger = ScaffoldMessenger.of(context);
    final share = ref.read(shareServiceProvider);
    setState(() => _sharing = true);
    try {
      final bytes = await renderRecapImage(context, recap);
      if (bytes == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't make the recap image")),
        );
        return;
      }
      final dir = await share.shareDirectory();
      final file = File(p.join(dir.path, recapFileName(recap.period)));
      await file.writeAsBytes(bytes);
      final opened = await share.shareFile(
        path: file.path,
        mimeType: 'image/png',
        text: recapShareCaption(recap, appShareUrl),
        preferTelegram: false,
      );
      if (!opened) {
        messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't open the share sheet")),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make the recap image")),
      );
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // A new period starts again at the intro page.
    ref.listen(recapPeriodProvider, (_, _) {
      if (_pages.hasClients) _pages.jumpToPage(0);
      if (mounted) setState(() => _page = 0);
    });

    final scheme = Theme.of(context).colorScheme;
    final period = ref.watch(recapPeriodProvider);
    final async = ref.watch(currentRecapProvider);
    final recap = async.value;
    final topInset = MediaQuery.paddingOf(context).top;

    final Widget body;
    if (recap == null) {
      body = async.hasError
          ? Center(
              child: MessageView(
                icon: Icons.error_outline_rounded,
                title: "Couldn't load your recap",
                message: friendlyError(async.error!),
                action: TextButton(
                  onPressed: () => ref.invalidate(currentRecapProvider),
                  child: const Text('Try again'),
                ),
              ),
            )
          : const Center(child: ExpressiveLoader());
    } else {
      final kinds = recapPages(recap);
      if (kinds.isEmpty) {
        body = Padding(
          padding: EdgeInsets.only(top: topInset + 72),
          child: MessageView(
            icon: Icons.insights_outlined,
            title: 'No listening in ${recapPeriodTitle(period)}',
            message: 'Songs you play for 30 seconds show up here.',
          ),
        );
      } else {
        final current = _page.clamp(0, kinds.length - 1);
        body = LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            onTapUp: (d) => _onTap(d, constraints.maxWidth, kinds.length),
            child: PageView.builder(
              controller: _pages,
              itemCount: kinds.length,
              onPageChanged: (i) => setState(() => _page = i),
              itemBuilder: (_, i) => RecapStoryPage(
                page: kinds[i],
                recap: recap,
                tone: recapToneFor(scheme, i),
                topInset: topInset + 72,
                sharing: _sharing,
                onShare: () => _share(recap),
              ),
            ),
          ),
        );
        return _frame(
          scheme: scheme,
          body: body,
          pageCount: kinds.length,
          current: current,
          period: period,
          topInset: topInset,
        );
      }
    }

    return _frame(
      scheme: scheme,
      body: body,
      pageCount: 0,
      current: 0,
      period: period,
      topInset: topInset,
    );
  }

  Widget _frame({
    required ColorScheme scheme,
    required Widget body,
    required int pageCount,
    required int current,
    required RecapPeriod period,
    required double topInset,
  }) {
    final tone = recapToneFor(scheme, current);
    final fg = pageCount == 0 ? scheme.onSurface : tone.foreground;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        children: [
          Positioned.fill(child: body),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, topInset + 8, 8, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pageCount > 1)
                    _Segments(count: pageCount, current: current, color: fg),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: _pickPeriod,
                        style: TextButton.styleFrom(foregroundColor: fg),
                        iconAlignment: IconAlignment.end,
                        icon: const Icon(Icons.expand_more),
                        label: Text(recapPeriodTitle(period)),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Close',
                        color: fg,
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _pickPeriod() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _PeriodSheet(),
    );
  }
}

/// Story progress: one bar per page, filled up to the current page.
class _Segments extends StatelessWidget {
  const _Segments({
    required this.count,
    required this.current,
    required this.color,
  });

  final int count;
  final int current;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Page ${current + 1} of $count',
      child: ExcludeSemantics(
        child: Row(
          children: [
            for (var i = 0; i < count; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  height: 3,
                  decoration: BoxDecoration(
                    color: i <= current ? color : color.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Last 30 days, then every year with plays, newest first.
class _PeriodSheet extends ConsumerWidget {
  const _PeriodSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(recapPeriodProvider);
    final years = ref.watch(recapYearsProvider);

    void choose(RecapPeriod period) {
      ref.read(recapPeriodProvider.notifier).set(period);
      Navigator.of(context).pop();
    }

    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Last 30 days'),
            selected: current.isLast30Days,
            trailing: current.isLast30Days ? const Icon(Icons.check) : null,
            onTap: () => choose(const RecapPeriod.last30Days()),
          ),
          if (years.isLoading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
          for (final y in years.value ?? const <int>[])
            ListTile(
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text('$y'),
              selected: current.year == y,
              trailing: current.year == y ? const Icon(Icons.check) : null,
              onTap: () => choose(RecapPeriod.year(y)),
            ),
        ],
      ),
    );
  }
}
