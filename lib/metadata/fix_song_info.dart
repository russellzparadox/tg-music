import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/library_query.dart';
import '../core/models/track.dart';
import '../state/providers.dart';
import '../ui/util/errors.dart';
import 'meta_providers.dart';
import 'meta_service.dart';
import '../ui/widgets/oneui_dialog.dart';

/// Runs the automatic fix for [tracks] with a progress dialog and a summary
/// at the end. Only high-confidence matches are applied and songs that were
/// edited are never touched. Returns the summary (null when [tracks] is empty).
Future<FixSummary?> fixSongInfoWithUi(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {
  if (tracks.isEmpty) return null;
  final service = ref.read(metaServiceProvider);
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final progress = ValueNotifier<FixProgress>(
    FixProgress(0, tracks.length, '', const FixSummary()),
  );
  var cancelled = false;

  showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => PopScope(
      canPop: false,
      child: _ProgressDialog(
        progress: progress,
        onCancel: () => cancelled = true,
      ),
    ),
  );

  FixSummary? summary;
  try {
    summary = await service.autoFix(
      tracks,
      onProgress: (p) => progress.value = p,
      isCancelled: () => cancelled,
    );
  } catch (e) {
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(friendlyError(e)),
      ),
    );
  } finally {
    navigator.pop(); // the progress dialog
    progress.dispose();
  }
  if (summary != null && navigator.mounted) {
    await showAppDialog<void>(
      context: navigator.context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.auto_fix_high_rounded),
        title: const Text('Song info fixed'),
        content: Text(summary!.describe()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
  return summary;
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.progress, required this.onCancel});

  final ValueNotifier<FixProgress> progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<FixProgress>(
      valueListenable: progress,
      builder: (context, p, _) {
        final fraction = p.total == 0 ? null : p.done / p.total;
        return AlertDialog(
          title: const Text('Fixing song info'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: fraction),
              const SizedBox(height: 12),
              Text('${p.done} of ${p.total}'),
              const SizedBox(height: 4),
              Text(
                p.current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Text('${p.summary.updated} updated so far'),
            ],
          ),
          actions: [TextButton(onPressed: onCancel, child: const Text('Stop'))],
        );
      },
    );
  }
}

/// A ready-made Settings row: "Fix song info automatically". Fixes every song
/// in the library that was not edited before; asks first because it contacts
/// iTunes, Deezer and MusicBrainz.
class FixSongInfoTile extends ConsumerWidget {
  const FixSongInfoTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      leading: const Icon(Icons.auto_fix_high_rounded),
      title: const Text('Fix song info automatically'),
      subtitle: const Text(
        'Looks songs up online and fills in title, artist, album, year and '
        'cover when the match is certain. Songs you edited are never changed.',
      ),
      onTap: () async {
        final ok = await showAppDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Fix song info?'),
            content: const Text(
              'Every song in your library is looked up on iTunes, Deezer and '
              'MusicBrainz. Only certain matches are applied. This can take a '
              'while for a large library.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Start'),
              ),
            ],
          ),
        );
        if (ok != true || !context.mounted) return;
        final tracks = await ref
            .read(repositoryProvider)
            .tracks(const LibraryQuery());
        if (!context.mounted) return;
        await fixSongInfoWithUi(context, ref, tracks);
      },
    );
  }
}
