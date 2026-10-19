import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/diagnostics.dart';
import '../../core/models/track.dart';
import '../../export/media_export_service.dart';
import '../../state/export_providers.dart';
import '../../state/providers.dart';
import '../util/errors.dart';
import 'expressive_loader.dart';
import 'oneui_dialog.dart';

/// Above this many songs the library export asks first (feature A).
const _confirmAbove = 50;

/// Saves [tracks] to Music/TG Music with a live progress snackbar and a
/// result snackbar (feature A). A single track is downloaded first if needed;
/// for several tracks only the downloaded ones are saved.
Future<void> exportTracksWithUi(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  String? label,
}) async {
  // Capture everything that depends on the context before any await.
  final messenger = ScaffoldMessenger.maybeOf(context);
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final service = ref.read(mediaExportServiceProvider);

  if (messenger == null) return;
  final single = tracks.length == 1 ? tracks.first : null;
  final ready = single != null
      ? tracks
      : tracks.where((t) => t.isDownloaded).toList();
  final notDownloaded = tracks.length - ready.length;

  if (ready.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Nothing downloaded to save'),
      ),
    );
    return;
  }
  Diagnostics.log(
    'export',
    'start ${label ?? 'tracks'}: ${ready.length} songs',
  );

  final progress = ValueNotifier<ExportProgress>(
    ExportProgress(done: 0, total: ready.length),
  );
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(days: 1),
      content: ValueListenableBuilder<ExportProgress>(
        valueListenable: progress,
        builder: (context, p, _) => Row(
          children: [
            const ExpressiveLoader(size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                p.currentTitle == null
                    ? 'Saving...'
                    : 'Saving ${p.done + 1} of ${p.total}: ${p.currentTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  color: scheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  ExportProgress? last;
  String? failure;
  try {
    await for (final p in service.exportTracks(
      ready,
      downloadMissing: single != null,
    )) {
      last = p;
      progress.value = p;
    }
  } catch (e, st) {
    Diagnostics.recordError('export', e, st);
    failure = friendlyError(e);
  } finally {
    messenger.hideCurrentSnackBar();
    progress.dispose();
  }

  if (last != null && last.permissionDenied) {
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('Allow storage access to save songs'),
        action: SnackBarAction(
          label: 'Settings',
          onPressed: () => openAppSettings(),
        ),
      ),
    );
    return;
  }
  if (failure != null) {
    messenger.showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(failure)),
    );
    return;
  }
  if (last == null) return;
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(_resultText(last, single, notDownloaded)),
    ),
  );
}

/// Result line such as "Saved 12 songs to Music/TG Music, 2 already saved".
String _resultText(ExportProgress p, Track? single, int notDownloaded) {
  final parts = <String>[];
  if (p.saved > 0) {
    parts.add(
      p.saved == 1 && single != null
          ? 'Saved ${single.title} to Music/TG Music'
          : 'Saved ${p.saved} ${p.saved == 1 ? 'song' : 'songs'} to Music/TG Music',
    );
  } else if (p.failed > 0) {
    parts.add('Could not save ${p.failed} ${p.failed == 1 ? 'song' : 'songs'}');
  } else if (p.skipped > 0) {
    parts.add('Already saved');
  } else {
    parts.add('Nothing to save');
  }
  if (p.saved > 0 && p.skipped > 0) parts.add('${p.skipped} already saved');
  if (p.saved > 0 && p.failed > 0) parts.add('${p.failed} failed');
  if (notDownloaded > 0) {
    parts.add('$notDownloaded not downloaded were skipped');
  }
  return parts.join(', ');
}

/// Saves every downloaded song in the library. Asks first above 50 songs.
Future<void> exportAllDownloadedWithUi(
  BuildContext context,
  WidgetRef ref,
) async {
  final repo = ref.read(repositoryProvider);
  final tracks = await repo.downloadedTracks();
  if (!context.mounted) return;
  if (tracks.length > _confirmAbove) {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Save ${tracks.length} songs to Music/TG Music?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  await exportTracksWithUi(context, ref, tracks, label: 'library');
}
