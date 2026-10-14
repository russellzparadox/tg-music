import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/providers.dart';
import '../util/errors.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import 'chat_picker_screen.dart';
import 'diagnostics_screen.dart';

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

  Future<void> _downloadAll() async {
    setState(() => _busy = true);
    try {
      final all = await ref.read(repositoryProvider).tracks(const LibraryQuery());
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
      ref.read(downloadServiceProvider).downloadAll(pending).catchError((Object e) {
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
        subtitle: const Text('Recent app events, to copy when reporting a problem'),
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
          applicationLegalese:
              'Plays audio from your Telegram chats. Not affiliated with Telegram.',
        ),
      ),
    ];
    final danger = <Widget>[
      ListTile(
        leading: Icon(Icons.logout, color: theme.colorScheme.error),
        title: Text('Log out', style: TextStyle(color: theme.colorScheme.error)),
        enabled: !_busy,
        onTap: _logOut,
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
                _group(main),
                const SizedBox(height: 16),
                _group(danger),
              ],
            ),
          ),
        ],
      ),
    );
  }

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
