import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/yt_account_providers.dart';
import '../../state/youtube_providers.dart';
import '../../youtube/auth/yt_session.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import '../widgets/cover_art.dart';
import 'youtube/yt_account_actions.dart';

/// The YouTube Music settings: on/off, autoplay of similar songs and clearing
/// the stream cache, then (only when on) the Account group (sign in, sync
/// likes, sign out).
class YouTubeSettingsGroup extends ConsumerWidget {
  const YouTubeSettingsGroup({super.key, required this.leadingFor});

  /// The settings screen's leading-icon builder, so every style matches.
  final Widget Function(IconData icon) leadingFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(youTubeEnabledProvider);
    final autoplay = ref.watch(youTubeAutoplayProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _mainGroup(context, ref, on, autoplay, leadingFor),
        if (on) _AccountGroup(leadingFor: leadingFor),
      ],
    );
  }

  Widget _mainGroup(
    BuildContext context,
    WidgetRef ref,
    bool on,
    bool autoplay,
    Widget Function(IconData icon) leadingFor,
  ) {
    return AppleGroup(
      separatorInset: 60,
      footer:
          'YouTube Music is unofficial: it can stop working when YouTube '
          'changes its service.',
      children: [
        SwitchListTile(
          secondary: leadingFor(Icons.play_circle_outline_rounded),
          title: const Text('Use YouTube Music'),
          subtitle: const Text(
            'Search and play YouTube Music songs. Off hides every YouTube '
            'screen and song.',
          ),
          value: on,
          onChanged: (v) => ref.read(youTubeEnabledProvider.notifier).set(v),
        ),
        if (on) ...[
          SwitchListTile(
            secondary: leadingFor(Icons.auto_awesome_outlined),
            title: const Text('Autoplay similar songs'),
            subtitle: const Text(
              'When a YouTube song ends the queue, add songs like it.',
            ),
            value: autoplay,
            onChanged: (v) => ref.read(youTubeAutoplayProvider.notifier).set(v),
          ),
          ListTile(
            leading: leadingFor(Icons.cleaning_services_outlined),
            title: const Text('Clear saved YouTube streams'),
            subtitle: const Text(
              'Frees storage. Songs you played will load from YouTube again.',
            ),
            onTap: () => _clearCache(context, ref),
          ),
        ],
      ],
    );
  }

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final removed = await ref.read(ytPlaybackProvider).clearStreamCache();
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            removed == 0
                ? 'The stream cache is already empty'
                : 'Stream cache cleared ($removed file${removed == 1 ? '' : 's'})',
          ),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(friendlyError(e)),
        ),
      );
    }
  }
}

/// The "Account" group at the top of YouTube Music settings: sign in (or sign
/// in again), the account with its sync setting and sign out.
class _AccountGroup extends ConsumerWidget {
  const _AccountGroup({required this.leadingFor});

  final Widget Function(IconData icon) leadingFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(ytAuthProvider);
    final syncLikes = ref.watch(ytSyncLikesProvider);
    final rows = <Widget>[];
    if (auth.isSignedIn) {
      final account = auth.account;
      rows.addAll([
        ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: CoverArt(url: account?.avatarUrl, size: 40, radius: 20),
          ),
          title: Text(account?.displayName ?? 'YouTube Music account'),
          subtitle: account?.handle == null ? null : Text(account!.handle!),
        ),
        SwitchListTile(
          secondary: leadingFor(Icons.sync_rounded),
          title: const Text('Sync likes with YouTube Music'),
          subtitle: const Text(
            'Likes here are sent to YouTube Music, and songs you liked there '
            'are liked here.',
          ),
          value: syncLikes,
          onChanged: (v) => ref.read(ytSyncLikesProvider.notifier).set(v),
        ),
        ListTile(
          leading: Icon(
            Icons.logout_rounded,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(
            'Sign out',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          onTap: () => signOutOfYtMusic(context, ref),
        ),
      ]);
    } else if (auth.status == YtAuthStatus.expired) {
      rows.add(
        ListTile(
          leading: leadingFor(Icons.login_rounded),
          title: const Text('Sign in again'),
          subtitle: const Text(
            'Your YouTube Music sign-in has expired. Your library is saved on '
            'this phone until you sign in again.',
          ),
          onTap: () => signInToYtMusic(context, ref),
        ),
      );
    } else {
      rows.add(
        ListTile(
          leading: leadingFor(Icons.login_rounded),
          title: const Text('Sign in to YouTube Music'),
          subtitle: const Text(
            'Adds your liked songs, library playlists and history, and syncs '
            'likes both ways.',
          ),
          onTap: () => signInToYtMusic(context, ref),
        ),
      );
    }
    return AppleGroup(
      header: 'Account',
      separatorInset: 60,
      footer:
          'The sign-in stays on this phone. It is never included in backups.',
      children: rows,
    );
  }
}
