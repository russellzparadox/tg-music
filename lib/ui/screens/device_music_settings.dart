import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../device/device_music_service.dart';
import '../../state/device_music_providers.dart';
import '../theme/apple_style.dart';
import '../util/format.dart';
import '../widgets/apple_list.dart';
import '../widgets/oneui_dialog.dart';

/// The folders found on the phone, for the exclude checklist.
final deviceFoldersProvider = FutureProvider.autoDispose<List<DeviceFolder>>(
  (ref) => ref.watch(deviceMusicServiceProvider).folders(),
);

/// The "Device music" group of the settings screen: on/off, Rescan with its
/// progress and song count, and the folders to leave out.
class DeviceMusicSettingsGroup extends ConsumerWidget {
  const DeviceMusicSettingsGroup({super.key, required this.leadingFor});

  /// The settings screen's leading-icon builder, so both styles match.
  final Widget Function(IconData icon) leadingFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(deviceMusicEnabledProvider);
    final count = ref.watch(deviceSongCountProvider).value;
    final progress = ref.watch(deviceSyncProgressProvider).value;
    final excluded = ref.watch(deviceMusicExcludedProvider);
    final chev = context.isApple ? const AppleChevron() : null;
    final rows = <Widget>[
      SwitchListTile(
        secondary: leadingFor(Icons.phone_android_rounded),
        title: const Text('Device music'),
        subtitle: const Text(
          'Songs already on this phone. Turning it off removes them from '
          'the library; the files stay where they are.',
        ),
        value: on,
        onChanged: (v) => _setEnabled(context, ref, v),
      ),
      if (on) ...[
        ListTile(
          leading: leadingFor(Icons.sync_rounded),
          title: const Text('Rescan'),
          subtitle: Text(_rescanLabel(progress, count)),
          trailing: progress == null
              ? null
              : SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    value: progress.scanning || progress.total == 0
                        ? null
                        : progress.done / progress.total,
                  ),
                ),
          enabled: progress == null,
          onTap: () => _rescan(context, ref),
        ),
        ListTile(
          leading: leadingFor(Icons.folder_outlined),
          title: const Text('Folders'),
          subtitle: Text(
            excluded.isEmpty
                ? 'All folders are included'
                : '${excluded.length} folder${excluded.length == 1 ? '' : 's'} left out',
          ),
          trailing: chev,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const DeviceMusicFoldersScreen(),
            ),
          ),
        ),
      ],
    ];
    return AppleGroup(
      header: 'Device music',
      separatorInset: 60,
      children: rows,
    );
  }

  static String _rescanLabel(DeviceSyncProgress? p, int? count) {
    if (p != null) {
      if (p.scanning) return 'Scanning…';
      return 'Saving ${p.done} of ${p.total}…';
    }
    if (count == null) return 'Counting songs…';
    return '${songCountLabel(count)} on this device';
  }

  static String _errorText(String? code) => code == 'PERMISSION'
      ? 'Allow access to music on this phone to use device music.'
      : 'Could not read the music on this phone.';

  Future<void> _setEnabled(BuildContext context, WidgetRef ref, bool on) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final notifier = ref.read(deviceMusicEnabledProvider.notifier);
    if (!on) {
      // Turning this off removes every device song from the library at once.
      final n = ref.read(deviceSongCountProvider).value;
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            n == null
                ? 'Remove device songs?'
                : 'Remove $n song${n == 1 ? '' : 's'} from your library?',
          ),
          content: const Text('The files stay on the phone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      if (!context.mounted) return;
      await notifier.set(false);
      try {
        await ref.read(deviceMusicServiceProvider).forgetDeviceSongs();
      } catch (_) {
        // The rows stay until the next sync; the setting is already off.
      }
      return;
    }
    // Scan first (this asks for the permission): the setting turns on only
    // when the music can be read.
    final result = await ref
        .read(deviceMusicServiceProvider)
        .rescan(askPermission: true);
    if (!context.mounted) return;
    if (!result.ok) {
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(_errorText(result.error)),
        ),
      );
      return;
    }
    await notifier.set(true);
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          'Found ${songCountLabel(result.songCount)} on this device',
        ),
      ),
    );
  }

  Future<void> _rescan(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await ref
        .read(deviceMusicServiceProvider)
        .rescan(askPermission: true);
    if (!context.mounted) return;
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          result.ok
              ? '${songCountLabel(result.songCount)} on this device'
              : _errorText(result.error),
        ),
      ),
    );
  }
}

/// Checklist of the folders with songs. Unticked folders are left out of the
/// library; their songs are removed from it (the files stay).
class DeviceMusicFoldersScreen extends ConsumerWidget {
  const DeviceMusicFoldersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(deviceFoldersProvider);
    final excluded = ref.watch(deviceMusicExcludedProvider);
    final body = folders.when(
      skipLoadingOnReload: true,
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Could not read the folders on this phone.'),
      ),
      data: (list) => list.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No songs found on this phone. Allow access to music, then rescan.',
              ),
            )
          : AppleGroup(
              footer: 'Untick a folder to leave its songs out of your library.',
              separatorInset: 16,
              children: [
                for (final f in list)
                  CheckboxListTile(
                    key: ValueKey('device-folder-${f.path}'),
                    value: !excluded.contains(f.path),
                    title: Text(
                      f.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(songCountLabel(f.songCount)),
                    onChanged: (_) => _toggle(ref, f.path),
                  ),
              ],
            ),
    );
    return AppleScrollPage(
      title: 'Folders',
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([const SizedBox(height: 8), body]),
        ),
      ],
    );
  }

  Future<void> _toggle(WidgetRef ref, String path) async {
    await ref.read(deviceMusicExcludedProvider.notifier).toggle(path);
    // Apply the change to the library now.
    await ref.read(deviceMusicServiceProvider).rescan();
  }
}
