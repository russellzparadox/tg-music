import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/home_providers.dart';
import '../../state/providers.dart';
import '../../state/youtube_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../widgets/home_carousel.dart';
import '../widgets/message_view.dart';
import 'chat_picker_screen.dart';
import 'history_screen.dart';
import 'stats_screen.dart';
import 'youtube/yt_home_section.dart';

/// Home tab: quick picks and listening sections built from play history.
/// Sections refresh by themselves when a qualified play changes the library.
class HomeTab extends ConsumerWidget {
  const HomeTab({super.key});

  static final _providers = [
    quickPicksProvider,
    recentlyPlayedProvider,
    mostPlayedProvider,
    forgottenFavoritesProvider,
    recentlyAddedProvider,
  ];

  Future<void> _refresh(WidgetRef ref) async {
    for (final p in _providers) {
      ref.invalidate(p);
    }
    // Keep the indicator up until the newest list is back.
    await ref
        .read(recentlyAddedProvider.future)
        .catchError((Object _) => <Track>[]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final values = [for (final p in _providers) ref.watch(p)];
    final added = values[4];

    if (added.hasError && !added.hasValue) {
      return MessageView(
        icon: Icons.error_outline_rounded,
        title: "Couldn't load your library",
        message: friendlyError(added.error!),
        action: FilledButton.tonal(
          onPressed: () => _refresh(ref),
          child: const Text('Retry'),
        ),
      );
    }
    if (values.any((v) => !v.hasValue && !v.hasError)) {
      return const _HomeSkeleton();
    }

    List<Track> listOf(int i) => values[i].value ?? const [];
    final quick = listOf(0);
    final recent = listOf(1);
    final most = listOf(2);
    final forgotten = listOf(3);
    final newest = listOf(4);

    final ytOn = ref.watch(youTubeEnabledProvider);

    if (newest.isEmpty) {
      final empty = MessageView(
        icon: Icons.library_music_outlined,
        title: 'No songs yet',
        message: 'Choose the chats that contain your music.',
        action: FilledButton.tonal(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const ChatPickerScreen()),
          ),
          child: const Text('Choose chats'),
        ),
      );
      if (!ytOn) return empty;
      // YouTube Music works without any Telegram songs: its section stays.
      return ListView(
        padding: EdgeInsets.only(
          top: 8 + context.appleTopInset,
          bottom: 16 + context.appleBottomInset,
        ),
        children: [
          const YtHomeSection(),
          SizedBox(height: 280, child: empty),
        ],
      );
    }

    void play(List<Track> list, int i) => unawaited(
      ref.read(playerServiceProvider).playQueue(list, startIndex: i),
    );

    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));

    final hasPlays =
        quick.isNotEmpty ||
        recent.isNotEmpty ||
        most.isNotEmpty ||
        forgotten.isNotEmpty;

    final sections = <Widget>[
      if (ytOn) const YtHomeSection(),
      if (!hasPlays) const _NoPlaysHint(),
      if (quick.isNotEmpty)
        HomeCarousel(
          title: 'Quick picks',
          tracks: quick,
          onPlay: (i) => play(quick, i),
        ),
      if (recent.isNotEmpty)
        HomeCarousel(
          title: 'Recently played',
          tracks: recent,
          onPlay: (i) => play(recent, i),
          trailing: TextButton(
            onPressed: () => push(const HistoryScreen()),
            child: const Text('History'),
          ),
        ),
      if (most.isNotEmpty)
        HomeCarousel(
          title: 'Most played',
          tracks: most,
          onPlay: (i) => play(most, i),
          trailing: TextButton(
            onPressed: () => push(const StatsScreen()),
            child: const Text('Stats'),
          ),
        ),
      if (forgotten.isNotEmpty)
        HomeCarousel(
          title: 'Forgotten favorites',
          tracks: forgotten,
          onPlay: (i) => play(forgotten, i),
        ),
      HomeCarousel(
        title: 'Recently added',
        tracks: newest,
        onPlay: (i) => play(newest, i),
      ),
    ];

    return RefreshIndicator(
      onRefresh: () => _refresh(ref),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: 8 + context.appleTopInset,
          bottom: 16 + context.appleBottomInset,
        ),
        itemCount: sections.length,
        separatorBuilder: (_, _) => const SizedBox(height: 16),
        itemBuilder: (_, i) => sections[i],
      ),
    );
  }
}

/// Shown above Recently added until the first qualified play.
class _NoPlaysHint extends StatelessWidget {
  const _NoPlaysHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(Corners.l),
        ),
        child: Row(
          children: [
            Icon(Icons.play_circle_outline, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Play something and your picks show up here',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two placeholder carousels while the sections load (no spinner).
class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final c =
        context.apple?.fill ??
        Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget block(double w, double h, double r) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(r),
      ),
    );
    Widget section() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: block(120, 16, 8),
        ),
        SizedBox(
          height: homeCarouselHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: 3,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, _) => Align(
              alignment: Alignment.topCenter,
              child: block(140, 140, Corners.lg),
            ),
          ),
        ),
      ],
    );
    return ExcludeSemantics(
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: 8 + context.appleTopInset,
          bottom: 16 + context.appleBottomInset,
        ),
        children: [section(), const SizedBox(height: 16), section()],
      ),
    );
  }
}
