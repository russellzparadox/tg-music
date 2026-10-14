import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../player/player_service.dart';
import '../../state/providers.dart';
import '../../state/ui_providers.dart';
import '../util/format.dart';
import '../widgets/cover_art.dart';
import '../widgets/queue_sheet.dart';

void openNowPlaying(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const NowPlayingScreen()),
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
        actions: [
          IconButton(
            tooltip: 'Queue',
            icon: const Icon(Icons.queue_music),
            onPressed: () => showQueueSheet(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Hero(
                      tag: 'cover-${track.id}',
                      child: Material(
                        color: Colors.transparent,
                        child: CoverArt(
                          path: track.coverPath,
                          radius: 28,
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
              Slider(
                value: position,
                max: max,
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
                    Text(formatDuration(Duration(milliseconds: position.round()))),
                    Text(formatDuration(state.duration)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _ModeButton(
                    tooltip: 'Shuffle',
                    active: state.shuffle,
                    icon: Icons.shuffle,
                    onPressed: () => player.setShuffle(!state.shuffle),
                  ),
                  IconButton(
                    tooltip: 'Previous',
                    iconSize: 40,
                    icon: const Icon(Icons.skip_previous),
                    onPressed: () => player.previous(),
                  ),
                  _PlayButton(
                    playing: state.playing,
                    buffering: state.buffering,
                    onPressed: () => player.togglePlay(),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    iconSize: 40,
                    icon: const Icon(Icons.skip_next),
                    onPressed: () => player.next(),
                  ),
                  _ModeButton(
                    tooltip: switch (state.repeat) {
                      RepeatMode.off => 'Repeat off',
                      RepeatMode.all => 'Repeat all',
                      RepeatMode.one => 'Repeat one',
                    },
                    active: state.repeat != RepeatMode.off,
                    icon: state.repeat == RepeatMode.one
                        ? Icons.repeat_one
                        : Icons.repeat,
                    onPressed: () => player.cycleRepeat(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Up next · ${state.queue.length}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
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
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                '${track.artist} · ${track.album}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: track.favorite ? 'Remove from favorites' : 'Add to favorites',
          iconSize: 28,
          icon: Icon(track.favorite ? Icons.favorite : Icons.favorite_border),
          color: track.favorite ? theme.colorScheme.error : null,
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
        ? IconButton.filledTonal(
            tooltip: tooltip,
            icon: Icon(icon),
            onPressed: onPressed,
          )
        : IconButton(
            tooltip: tooltip,
            icon: Icon(icon),
            onPressed: onPressed,
          );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.playing,
    required this.buffering,
    required this.onPressed,
  });

  final bool playing;
  final bool buffering;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    if (buffering) {
      return const SizedBox(
        width: 72,
        height: 72,
        child: Center(
          child: SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
        ),
      );
    }
    return IconButton.filled(
      tooltip: playing ? 'Pause' : 'Play',
      iconSize: 40,
      padding: const EdgeInsets.all(16),
      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
      onPressed: onPressed,
    );
  }
}
