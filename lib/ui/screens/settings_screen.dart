import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/cover_loader_providers.dart';
import '../../state/cover_prefs.dart';
import '../../state/download_ahead_provider.dart';
import '../../state/cover_shape_provider.dart';
import '../../state/effects_providers.dart';
import '../../player/automix.dart';
import '../../state/fade_providers.dart';
import '../../state/providers.dart';
import '../../state/storage_providers.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import '../../state/appearance_providers.dart';
import '../../state/recycle_bin_providers.dart';
import '../../telegram/cover_bulk_loader.dart';
import '../util/errors.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import '../widgets/appearance_dialogs.dart';
import '../widgets/export_actions.dart';
import '../widgets/recycle_bin_actions.dart';
import 'backup_screen.dart';
import 'chat_picker_screen.dart';
import 'chats_screen.dart';
import 'diagnostics_screen.dart';
import 'equalizer_screen.dart';
import 'history_screen.dart';
import 'recycle_bin_screen.dart';
import 'stats_screen.dart';
import 'storage_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busy = false;

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Starts a bulk cover load, or cancels the one running.
  Future<void> _toggleCoverLoad() async {
    final loader = ref.read(coverBulkLoaderProvider);
    if (loader.current.running) {
      loader.cancel();
      return;
    }
    await loader.loadAll(retryFailed: true);
    if (!mounted || loader.wasCancelled) return;
    _snack(
      loader.current.total == 0 ? 'No songs need a cover' : 'Covers loaded',
    );
  }

  Future<void> _downloadAll() async {
    setState(() => _busy = true);
    try {
      final all = await ref
          .read(repositoryProvider)
          .tracks(const LibraryQuery());
      final pending = all.where((t) => !t.isDownloaded).toList();
      if (!mounted) return;
      if (pending.isEmpty) {
        _snack('Everything is already downloaded');
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Download all songs?'),
          content: Text(
            '${songCountLabel(pending.length)} will be downloaded in the background. '
            'This can use a lot of storage and data.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      // Fire and forget: progress shows through the download providers.
      ref.read(downloadServiceProvider).downloadAll(pending).catchError((
        Object e,
      ) {
        _snack(friendlyError(e));
      });
      _snack('Downloading ${songCountLabel(pending.length)} in the background');
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text(
          'This signs you out of Telegram and removes your library from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final player = ref.read(playerServiceProvider);
    final repo = ref.read(repositoryProvider);
    // Pop every pushed screen so the root gate's login flow is visible; this
    // disposes this screen, so the messenger is captured first.
    final messenger = ScaffoldMessenger.maybeOf(context);
    final auth = ref.read(authServiceProvider);
    Navigator.of(context).popUntil((r) => r.isFirst);
    // Stop playback: the queue points at files of the old account.
    await player.playQueue(const []);
    try {
      await repo.clearAll();
      await auth.logOut();
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final eq = ref.watch(eqSettingsProvider).value;
    final fade = ref.watch(fadeLengthProvider).value ?? FadePrefs.current;
    final ahead =
        ref.watch(downloadAheadProvider).value ?? DownloadAheadPrefs.current;
    final cache = ref.watch(cacheStatsProvider);
    final autoCovers =
        ref.watch(coverAutoLoadProvider).value ?? CoverAutoLoadPrefs.current;
    final coverLoad =
        ref.watch(coverLoadProgressProvider).value ?? const CoverLoadProgress();
    final missingCovers = ref.watch(coversMissingProvider).value ?? 0;
    final appearance = <Widget>[const CoverShapePicker()];
    final audio = <Widget>[
      ListTile(
        leading: const Icon(Icons.equalizer_rounded),
        title: const Text('Equalizer'),
        subtitle: Text(
          eq == null
              ? 'Loading…'
              : (eq.enabled ? _presetLabel(eq.preset) : 'Off'),
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const EqualizerScreen()),
        ),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.surround_sound_rounded),
        title: const Text('Stereo swipe effect'),
        subtitle: const Text('Pan the audio left or right as you swipe a song'),
        value: ref.watch(stereoSwipeProvider),
        onChanged: (v) => ref.read(stereoSwipeProvider.notifier).set(v),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.hearing_rounded),
        title: const Text('Preview songs while swiping'),
        subtitle: const Text(
          'Hear the next or previous song fade in as you drag',
        ),
        value: ref.watch(previewSwipeProvider),
        onChanged: (v) => ref.read(previewSwipeProvider.notifier).set(v),
      ),
      ListTile(
        leading: const Icon(Icons.blur_linear_rounded),
        title: const Text('Song transitions'),
        subtitle: Text(_fadeLabel(fade)),
        onTap: () => _pickFade(fade),
      ),
      ListTile(
        leading: const Icon(Icons.download_for_offline_outlined),
        title: const Text('Download ahead'),
        subtitle: Text(_aheadLabel(ahead)),
        onTap: () => _pickAhead(ahead),
      ),
    ];
    final storage = <Widget>[
      ListTile(
        leading: const Icon(Icons.storage_rounded),
        title: const Text('Storage'),
        subtitle: Text(
          cache.when(
            skipLoadingOnReload: true,
            data: (s) => '${_bytesLabel(s.totalBytes)} used',
            loading: () => 'Calculating...',
            error: (e, _) => 'Could not measure',
          ),
        ),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const StorageScreen())),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.image_outlined),
        title: const Text('Auto-load covers'),
        subtitle: const Text(
          "Fetch every song's cover from Telegram in the background",
        ),
        value: autoCovers,
        onChanged: (v) => CoverAutoLoadPrefs.set(v),
      ),
      ListTile(
        leading: const Icon(Icons.image_search_rounded),
        title: const Text('Load all covers now'),
        subtitle: Text(
          coverLoad.running
              ? 'Loading ${coverLoad.done} of ${coverLoad.total}…'
              : 'Loads covers for $missingCovers songs without one',
        ),
        trailing: coverLoad.running
            ? SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  value: coverLoad.total == 0
                      ? null
                      : coverLoad.done / coverLoad.total,
                ),
              )
            : null,
        onTap: _toggleCoverLoad,
      ),
      ListTile(
        leading: const Icon(Icons.save_alt_rounded),
        title: const Text('Save downloaded songs to phone'),
        enabled: !_busy,
        onTap: () => exportAllDownloadedWithUi(context, ref),
      ),
    ];
    final chats = <Widget>[
      ListTile(
        leading: const Icon(Icons.forum_rounded),
        title: const Text('Chats'),
        subtitle: const Text('Choose which chats to pull music from'),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const ChatsScreen())),
      ),
    ];
    final background = ref.watch(playerBackgroundProvider);
    final blackTheme = ref.watch(blackThemeProvider);
    final look = <Widget>[
      ListTile(
        leading: const Icon(Icons.wallpaper_rounded),
        title: const Text('Player background'),
        subtitle: Text(playerBackgroundLabel(background)),
        onTap: () => showPlayerBackgroundDialog(context, ref),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.contrast_rounded),
        title: const Text('Pure black theme'),
        subtitle: const Text(
          'Darker surfaces in dark mode (saves power on OLED)',
        ),
        value: blackTheme,
        onChanged: (v) => ref.read(blackThemeProvider.notifier).set(v),
      ),
    ];
    final listening = <Widget>[
      ListTile(
        leading: const Icon(Icons.insights_rounded),
        title: const Text('Listening stats'),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const StatsScreen())),
      ),
      ListTile(
        leading: const Icon(Icons.history_rounded),
        title: const Text('Play history'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const HistoryScreen())),
      ),
    ];
    final data = <Widget>[
      ListTile(
        leading: const Icon(Icons.delete_sweep_outlined),
        title: const Text('Recycle bin'),
        subtitle: const Text('Songs you moved out of your library'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const RecycleBinScreen()),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.settings_backup_restore_rounded),
        title: const Text('Backup and restore'),
        subtitle: const Text('Playlists, history and settings'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const BackupScreen())),
      ),
    ];
    final main = <Widget>[
      ListTile(
        leading: const Icon(Icons.library_music_outlined),
        title: const Text('Music sources'),
        subtitle: const Text('Choose which Telegram chats to import from'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const ChatPickerScreen()),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.download_outlined),
        title: const Text('Download all'),
        subtitle: const Text('Save every song to this device'),
        enabled: !_busy,
        onTap: _downloadAll,
      ),
      ListTile(
        leading: const Icon(Icons.bug_report_outlined),
        title: const Text('Diagnostics'),
        subtitle: const Text(
          'Recent app events, to copy when reporting a problem',
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen()),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.info_outline),
        title: const Text('About'),
        onTap: () => showAboutDialog(
          context: context,
          applicationName: 'TG Music',
          applicationVersion: '1.0.0',
          applicationLegalese: 'Plays audio from your Telegram chats. Not affiliated with Telegram.',
        ),
      ),
    ];
    final danger = <Widget>[
      ListTile(
        leading: Icon(Icons.logout, color: theme.colorScheme.error),
        title: Text(
          'Log out',
          style: TextStyle(color: theme.colorScheme.error),
        ),
        enabled: !_busy,
        onTap: _logOut,
      ),
    ];
    final allowChatDelete = ref.watch(allowChatDeleteProvider);
    final dangerZone = <Widget>[
      SwitchListTile(
        secondary: Icon(
          Icons.delete_forever_rounded,
          color: theme.colorScheme.error,
        ),
        title: const Text('Allow deleting songs from Telegram chats'),
        subtitle: const Text(
          'Lets you delete the original message from the chat. Cannot be undone.',
        ),
        value: allowChatDelete,
        onChanged: (v) async {
          if (!v) {
            await ref.read(allowChatDeleteProvider.notifier).set(false);
            return;
          }
          final ok = await confirmEnableChatDelete(context, ref);
          if (ok && mounted) {
            await ref.read(allowChatDeleteProvider.notifier).set(true);
          }
        },
      ),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                _group(chats),
                const SizedBox(height: 16),
                _header('Appearance'),
                _group([...appearance, ...look]),
                const SizedBox(height: 16),
                _header('Audio'),
                _group(audio),
                const SizedBox(height: 16),
                _header('Storage'),
                _group(storage),
                const SizedBox(height: 16),
                _header('Listening'),
                _group(listening),
                const SizedBox(height: 16),
                _header('Data'),
                _group(data),
                const SizedBox(height: 16),
                _group(main),
                const SizedBox(height: 16),
                _group(danger),
                const SizedBox(height: 16),
                _header('Danger zone'),
                _group(dangerZone),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Section label above a group; the section name is the only text on it.
  Widget _header(String text) {
    final theme = Theme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          text,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Future<void> _pickFade(FadeLength initial) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final current = FadePrefs.current;
          Future<void> choose(FadeLength option) async {
            await FadePrefs.set(option);
            if (!option.isAutoMix && ctx.mounted) {
              Navigator.of(ctx).pop();
            } else {
              setState(() {});
            }
          }

          Widget option(String label, bool selected, VoidCallback onTap) =>
              SimpleDialogOption(
                onPressed: onTap,
                child: Row(
                  children: [
                    Expanded(child: Text(label)),
                    if (selected) const Icon(Icons.check_rounded, size: 20),
                  ],
                ),
              );

          return SimpleDialog(
            title: const Text('Song transitions'),
            children: [
              for (final o in FadeLength.values)
                option(_fadeLabel(o), o == current, () => choose(o)),
              if (current.isAutoMix) ...[
                const Divider(),
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 4, 24, 4),
                  child: Text('Mix style'),
                ),
                option('Smooth: mix at the end of the song',
                    FadePrefs.mixStyle == MixStyle.smooth, () async {
                  await FadePrefs.setMixStyle(MixStyle.smooth);
                  setState(() {});
                }),
                option('DJ: mix at phrase boundaries',
                    FadePrefs.mixStyle == MixStyle.dj, () async {
                  await FadePrefs.setMixStyle(MixStyle.dj);
                  setState(() {});
                }),
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 8, 24, 4),
                  child: Text('Next song'),
                ),
                option('Follow my queue',
                    FadePrefs.nextSong == NextSongMode.followQueue, () async {
                  await FadePrefs.setNextSong(NextSongMode.followQueue);
                  setState(() {});
                }),
                option('Let AutoMix choose',
                    FadePrefs.nextSong == NextSongMode.autoMixChoose,
                    () async {
                  await FadePrefs.setNextSong(NextSongMode.autoMixChoose);
                  setState(() {});
                }),
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Done'),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  static String _fadeLabel(FadeLength length) =>
      switch (length) {
        FadeLength.off => 'Off',
        FadeLength.automix => 'AutoMix',
        _ => 'Crossfade ${length.seconds} s',
      };

  Future<void> _pickAhead(int current) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Download ahead'),
        children: [
          for (final option in DownloadAheadPrefs.choices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(option),
              child: Row(
                children: [
                  Expanded(child: Text(_aheadLabel(option))),
                  if (option == current)
                    const Icon(Icons.check_rounded, size: 20),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await DownloadAheadPrefs.set(picked);
  }

  static String _aheadLabel(int count) => switch (count) {
    0 => 'Off',
    1 => 'Next song',
    _ => 'Next $count songs',
  };

  static String _presetLabel(String preset) => preset.isEmpty
      ? 'Off'
      : '${preset[0].toUpperCase()}${preset.substring(1)}';

  static String _bytesLabel(int bytes) => bytes >= 1024 * 1024 * 1024
      ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

  /// A connected group of tiles with large outer and small inner corners.
  Widget _group(List<Widget> tiles) {
    final theme = Theme.of(context);
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          Material(
            color: theme.colorScheme.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: groupedRadius(i, tiles.length),
            ),
            child: tiles[i],
          ),
        ],
      ],
    );
  }
}

/// "Cover shape" setting: a horizontal row of preview tiles, one per shape.
/// The selected shape is highlighted; a tap saves it.
class CoverShapePicker extends ConsumerWidget {
  const CoverShapePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(coverShapeProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 0, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cover shape', style: theme.textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(
            'Shape of the Now Playing artwork and the mini player cover',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 100,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 16),
              itemCount: CoverShape.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final shape = CoverShape.values[i];
                return _CoverShapeTile(
                  shape: shape,
                  selected: shape == selected,
                  onTap: () => ref.read(coverShapeProvider.notifier).set(shape),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverShapeTile extends StatelessWidget {
  const _CoverShapeTile({
    required this.shape,
    required this.selected,
    required this.onTap,
  });

  final CoverShape shape;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Cover shape ${shape.label}',
      excludeSemantics: true,
      child: Material(
        color: selected
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 84,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: ClipPath(
                      clipper: PolygonClipper(shape.polygon),
                      child: ColoredBox(color: fill),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    shape.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
