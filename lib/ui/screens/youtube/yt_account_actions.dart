import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/yt_account_providers.dart';
import '../../../youtube/auth/yt_sign_in_screen.dart';
import '../../../youtube/cache/yt_cache_store.dart';

/// Opens the YouTube Music sign-in. On success the account is read, liked songs
/// are pulled and the account screens are refreshed.
Future<void> signInToYtMusic(BuildContext context, WidgetRef ref) async {
  final session = ref.read(ytSessionProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final container = ProviderScope.containerOf(context);
  final signedIn = await Navigator.of(context).push<bool>(
    MaterialPageRoute<bool>(builder: (_) => YtSignInScreen(session: session)),
  );
  if (signedIn != true) return;
  messenger?.showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('Signed in to YouTube Music'),
    ),
  );
  unawaited(_refreshAfterSignIn(container));
}

Future<void> _refreshAfterSignIn(ProviderContainer container) async {
  final service = container.read(ytAccountServiceProvider);
  await service.refreshAccount();
  await service.pullLikes();
  _refreshAccountPages(container);
}

void _refreshAccountPages(ProviderContainer container) {
  container.invalidate(ytHomeFeedProvider);
  container.invalidate(ytLikedSongsProvider);
  container.invalidate(ytHistoryProvider);
  container.invalidate(ytLibraryPlaylistsProvider);
}

/// Signs out: the stored cookie, the WebView cookies and the account cache go.
Future<void> signOutOfYtMusic(BuildContext context, WidgetRef ref) async {
  final container = ProviderScope.containerOf(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final cache = ref.read(ytCacheProvider);
  await ref.read(ytSessionProvider).signOut();
  try {
    await cache?.delete(YtCacheKeys.accountKeys);
  } catch (_) {
    // The saved pages are rebuilt from the network; nothing else depends on them.
  }
  _refreshAccountPages(container);
  messenger?.showSnackBar(
    const SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('Signed out of YouTube Music'),
    ),
  );
}
