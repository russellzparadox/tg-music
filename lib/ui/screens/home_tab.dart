import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/device_music_providers.dart';
import '../../state/downloaded_only_providers.dart';
import '../../state/home_providers.dart';
import '../../state/providers.dart';
import '../../state/sources_providers.dart';
import '../../state/youtube_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../widgets/home_carousel.dart';
import '../widgets/message_view.dart';
import '../widgets/sort_filter_bar.dart';
import '../../state/telegram_connection_providers.dart';
import 'chat_picker_screen.dart';
import 'history_screen.dart';
import 'source_pages.dart';
import 'stats_screen.dart';
import 'youtube/yt_home_section.dart';
import 'youtube/yt_search_screen.dart';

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
    final offline = ref.watch(isOfflineProvider);
    // The filter is on by its own choice, or while offline.
    final filterOn = ref.watch(homeDownloadedOnlyProvider) || offline;
    final filterRow = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DownloadedOnlyChip(
            selected: filterOn,
            onSelected: offline
                ? null
                : (v) => ref
                      .read(homeDownloadedOnlyProvider.notifier)
                      .set(v),
          ),
          if (offline) const OfflineChip(),
        ],
      ),
    );

    if (newest.isEmpty && filterOn) {
      // Nothing playable offline: the filter row stays so it can be turned off.
      return ListView(
        padding: EdgeInsets.only(
          top: 8 + context.appleTopInset,
          bottom: 16 + context.appleBottomInset,
        ),
        children: [
          filterRow,
          SizedBox(
            height: 280,
            child: MessageView(
              icon: Icons.download_done_outlined,
              title: 'No downloaded songs',
              message: offline
                  ? 'Download songs to listen without a connection.'
                  : 'Turn off Downloaded only to see every song.',
              action: offline
                  ? null
                  : FilledButton.tonal(
                      onPressed: () => ref
                          .read(homeDownloadedOnlyProvider.notifier)
                          .set(false),
                      child: const Text('Show all songs'),
                    ),
            ),
          ),
        ],
      );
    }

    if (newest.isEmpty) {
      final empty = const _EmptyLibrary();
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
      filterRow,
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

/// Library with no songs yet: the ways to get some, only the ones that are
/// available (Telegram is either connected or offered, YouTube Music only
/// while it is on).
class _EmptyLibrary extends ConsumerWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telegramOn = ref.watch(telegramOnProvider);
    final ytOn = ref.watch(youTubeEnabledProvider);
    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));
    return MessageView(
      icon: Icons.library_music_outlined,
      title: 'No songs yet',
      message: telegramOn
          ? 'Scan the music on this phone, or choose the Telegram chats that '
                'contain your music.'
          : 'Scan the music on this phone, or connect Telegram or YouTube Music.',
      action: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonal(
            onPressed: () => _scanDevice(context, ref),
            child: const Text('Scan music on this phone'),
          ),
          if (telegramOn)
            FilledButton.tonal(
              onPressed: () => push(const ChatPickerScreen()),
              child: const Text('Choose chats'),
            )
          else
            FilledButton.tonal(
              onPressed: () => push(const TelegramConnectScreen()),
              child: const Text('Connect Telegram'),
            ),
          if (ytOn)
            FilledButton.tonal(
              onPressed: () => push(const YtSearchScreen()),
              child: const Text('Explore YouTube Music'),
            ),
        ],
      ),
    );
  }

  /// Scans the phone for songs; the first scan also turns device music on.
  Future<void> _scanDevice(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await ref
        .read(deviceMusicServiceProvider)
        .rescan(askPermission: true);
    if (result.ok) {
      await ref.read(deviceMusicEnabledProvider.notifier).set(true);
    }
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          result.ok
              ? 'Found ${result.songCount} song${result.songCount == 1 ? '' : 's'} on this phone'
              : 'Allow access to music on this phone to find your songs.',
        ),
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
