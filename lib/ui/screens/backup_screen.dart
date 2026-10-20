import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../backup/backup_service.dart';
import '../../core/diagnostics.dart';
import '../../state/backup_providers.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../widgets/expressive_loader.dart';
import '../widgets/oneui_dialog.dart';

/// Backup and restore: saves playlists, history, favorites and settings to
/// one file through the system picker, and restores such a file.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

enum _Busy { none, backup, restore }

class _BackupScreenState extends ConsumerState<BackupScreen> {
  _Busy _busy = _Busy.none;

  bool get _isBusy => _busy != _Busy.none;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _group(
            _BackupRow(
              icon: Icons.upload_file_rounded,
              title: 'Save a backup file',
              subtitle: 'Playlists, history, favorites and settings',
              busy: _busy == _Busy.backup,
              enabled: !_isBusy,
              onTap: _backup,
            ),
          ),
          const SizedBox(height: 16),
          _group(
            _BackupRow(
              icon: Icons.download_rounded,
              title: 'Restore from a backup file',
              subtitle: 'Replaces playlists, history, favorites and settings on this device',
              busy: _busy == _Busy.restore,
              enabled: !_isBusy,
              onTap: _restore,
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Songs themselves are not included; they come back from '
              'Telegram. Sync your chats first, then restore, so favorites '
              'can be matched.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A single-tile Settings-style group.
  Widget _group(Widget tile) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: groupedRadius(0, 1)),
    child: tile,
  );

  Future<void> _backup() async {
    setState(() => _busy = _Busy.backup);
    try {
      final service = ref.read(backupServiceProvider);
      final files = ref.read(backupFilesProvider);
      final bytes = await service.buildBackup();
      final name = await files.save(service.suggestedFileName(), bytes);
      if (name == null || !mounted) return;
      _snack('Backup saved: $name');
    } catch (e) {
      Diagnostics.log('backup', 'backup failed: $e');
      if (mounted) _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  Future<void> _restore() async {
    setState(() => _busy = _Busy.restore);
    try {
      final files = ref.read(backupFilesProvider);
      final bytes = await files.open();
      if (bytes == null || !mounted) return;
      final service = ref.read(backupServiceProvider);
      final BackupSummary contents;
      try {
        contents = await service.inspect(bytes);
      } on FormatException catch (e) {
        if (mounted) _snack(e.message);
        return;
      }
      if (!mounted || !await _confirm(contents)) return;
      final applied = await service.restore(bytes);
      if (!mounted) return;
      await _showRestored(applied);
    } catch (e) {
      Diagnostics.log('backup', 'restore failed: $e');
      if (mounted) _snack(_errorText(e));
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  Future<bool> _confirm(BackupSummary s) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(backupCountsLabel(s)),
              const SizedBox(height: 12),
              const Text(
                'This replaces your current playlists, play history, favorites '
                'and settings.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _showRestored(BackupSummary s) async {
    final skipped = s.skippedFavorites;
    final close = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Backup restored'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (skipped > 0) ...[
                Text(
                  "${_count(skipped, 'song', 'songs')} weren't in your library "
                  'yet; sync, then restore again to recover their favorites.',
                ),
                const SizedBox(height: 12),
              ],
              const Text('Restart the app to apply every setting.'),
            ],
          ),
        ),
        actions: [
          // "Later" is the prominent choice; closing the app is secondary.
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Close app'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Later'),
          ),
        ],
      ),
    );
    if (close ?? false) await SystemNavigator.pop();
  }

  /// [friendlyError] knows TDLib and network errors; the file channel's
  /// StateError already carries a sentence written for the user.
  String _errorText(Object e) => e is StateError ? e.message : friendlyError(e);

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }
}

/// "3 playlists, 1,204 plays, 18 favorites, 42 settings".
String backupCountsLabel(BackupSummary s) => [
  _count(s.playlists, 'playlist', 'playlists'),
  _count(s.plays, 'play', 'plays'),
  _count(s.favorites, 'favorite', 'favorites'),
  _count(s.settings, 'setting', 'settings'),
].join(', ');

String _count(int n, String one, String many) =>
    '${_grouped(n)} ${n == 1 ? one : many}';

/// 1204 -> "1,204".
String _grouped(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

class _BackupRow extends StatelessWidget {
  const _BackupRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.busy,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: busy
          ? const SizedBox(
              width: 24,
              height: 24,
              child: Center(child: ExpressiveLoader(size: 20)),
            )
          : null,
      enabled: enabled,
      onTap: onTap,
    );
  }
}
