import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_route.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import '../widgets/cover_art.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/expressive_play_button.dart';
import '../widgets/queue_sheet.dart';
import '../widgets/wavy_seek_bar.dart';

void openNowPlaying(BuildContext context) {
  Navigator.of(context).push(
    ExpressiveRoute<void>(builder: (_) => const NowPlayingScreen()),
  );
}

/// Full player: big cover, seek bar, transport controls and favorite toggle.
class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  /// Slider position while the user drags; null when not dragging.
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerStateProvider);
    final current = state.current;
    final theme = Theme.of(context);

    if (current == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Nothing is playing')),
      );
    }

    final track = ref.watch(trackByIdProvider(current.id)).value ?? current;
    final player = ref.read(playerServiceProvider);
    final total = state.duration.inMilliseconds;
    final max = total > 0 ? total.toDouble() : 1.0;
    final position = (_dragMs ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, max);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Now playing'),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        leading: IconButton.filledTonal(
          tooltip: 'Back',
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          IconButton.filledTonal(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music_rounded),
            onPressed: () => showQueueSheet(context),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              theme.colorScheme.primaryContainer.withValues(alpha: 0.55),
              theme.colorScheme.surface,
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                const SizedBox(height: 8),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: Hero(
                          tag: 'cover-${track.id}',
                          flightShuttleBuilder: (ctx, anim, dir, from, to) {
                            final t = CurvedAnimation(
                                parent: dir == HeroFlightDirection.push
                                    ? anim
                                    : ReverseAnimation(anim),
                                curve: ExpressiveMotion.effectsDefault);
                            return ClipPath(
                              clipper: MorphClipper(
                                  Morph(MaterialShapes.circle,
                                      MaterialShapes.cookie9Sided),
                                  t),
                              child: to.widget is Hero
                                  ? (to.widget as Hero).child
                                  : const SizedBox.shrink(),
                            );
                          },
                          child: CoverArt(
                            path: track.coverPath,
                            shape: MaterialShapes.cookie9Sided,
                            icon: Icons.music_note,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                _TrackInfo(track: track, onToggleFavorite: () {
                  ref.read(repositoryProvider).setFavorite(track.id, !track.favorite);
                }),
                const SizedBox(height: 16),
                WavySeekBar(
                  value: position,
                  max: max,
                  playing: state.playing && !state.buffering,
                  onChanged: total > 0
                      ? (v) => setState(() => _dragMs = v)
                      : null,
                  onChangeEnd: total > 0
                      ? (v) {
                          setState(() => _dragMs = null);
                          player.seek(Duration(milliseconds: v.round()));
                        }
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatDuration(Duration(milliseconds: position.round())),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        formatDuration(state.duration),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                _LoadStatus(
                  trackId: track.id,
                  isDownloaded: track.isDownloaded,
                  buffering: state.buffering,
                  error: state.lastError,
                  onRetry: state.index == null
                      ? null
                      : () => player.skipTo(state.index!),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _ModeButton(
                      tooltip: 'Shuffle',
                      active: state.shuffle,
                      icon: Icons.shuffle_rounded,
                      onPressed: () => player.setShuffle(!state.shuffle),
                    ),
                    const SizedBox(width: 8),
                    // connected button group: prev | play | next, 4 dp apart
                    _TransportButton(
                      tooltip: 'Previous',
                      icon: Icons.skip_previous_rounded,
                      onPressed: () => player.previous(),
                      radius: const BorderRadius.horizontal(
                          left: Radius.circular(40), right: Radius.circular(12)),
                    ),
                    const SizedBox(width: 4),
                    state.buffering
                        ? const SizedBox(
                            width: 88,
                            height: 88,
                            child: Center(
                                child: ExpressiveLoader(size: 56)),
                          )
                        : Tooltip(
                            message: state.playing ? 'Pause' : 'Play',
                            child: ExpressivePlayButton(
                              size: 88,
                              playing: state.playing,
                              onPressed: () => player.togglePlay(),
                            ),
                          ),
                    const SizedBox(width: 4),
                    _TransportButton(
                      tooltip: 'Next',
                      icon: Icons.skip_next_rounded,
                      onPressed: () => player.next(),
                      radius: const BorderRadius.horizontal(
                          left: Radius.circular(12), right: Radius.circular(40)),
                    ),
                    const SizedBox(width: 8),
                    _ModeButton(
                      tooltip: switch (state.repeat) {
                        RepeatMode.off => 'Repeat off',
                        RepeatMode.all => 'Repeat all',
                        RepeatMode.one => 'Repeat one',
                      },
                      active: state.repeat != RepeatMode.off,
                      icon: state.repeat == RepeatMode.one
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      onPressed: () => player.cycleRepeat(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  onPressed: () => showQueueSheet(context),
                  icon: const Icon(Icons.queue_music_rounded),
                  label: Text('Up next · ${state.queue.length}'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under the seek bar: download progress while buffering, or the last
/// playback error with a Retry button.
class _LoadStatus extends ConsumerWidget {
  const _LoadStatus({
    required this.trackId,
    required this.isDownloaded,
    required this.buffering,
    required this.error,
    required this.onRetry,
  });

  final String trackId;
  final bool isDownloaded;
  final bool buffering;
  final String? error;
  final VoidCallback? onRetry;

  static String _mb(int bytes) => (bytes / 1048576).toStringAsFixed(1);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = error;
    if (message != null) {
      return Material(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
              if (onRetry != null)
                TextButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    if (!buffering) return const SizedBox.shrink();
    final progress = ref.watch(downloadForTrackProvider(trackId));
    final text = progress != null
        ? 'Downloading ${(progress.fraction * 100).round()}% · '
            '${_mb(progress.downloaded)} of ${_mb(progress.total)} MB'
        : isDownloaded
            ? 'Preparing…'
            : 'Downloading…';
    return Text(
      text,
      textAlign: TextAlign.center,
      style: theme.textTheme.labelMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.track, required this.onToggleFavorite});

  final Track track;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final favorite = track.favorite;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '${track.artist} · ${track.album}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          tooltip: favorite ? 'Remove from favorites' : 'Add to favorites',
          iconSize: 28,
          icon: Icon(favorite
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded),
          style: IconButton.styleFrom(
            backgroundColor: favorite ? scheme.errorContainer : null,
            foregroundColor: favorite ? scheme.onErrorContainer : null,
          ),
          onPressed: onToggleFavorite,
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.tooltip,
    required this.active,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final bool active;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return active
        ? IconButton.filled(
            tooltip: tooltip,
            iconSize: 24,
            icon: Icon(icon),
            onPressed: onPressed,
          )
        : IconButton(
            tooltip: tooltip,
            iconSize: 24,
            icon: Icon(icon),
            onPressed: onPressed,
          );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    required this.radius,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 56,
      height: 72,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: scheme.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, size: 32, color: scheme.onSecondaryContainer),
          ),
        ),
      ),
    );
  }
}
