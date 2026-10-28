import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/sources_providers.dart';
import '../../state/ui_providers.dart';
import '../../telegram/auth_service.dart';
import '../theme/apple_style.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import 'chat_picker_screen.dart';
import 'device_music_settings.dart';
import 'login_screen.dart';
import 'splash_screen.dart';
import '../widgets/connection_notice.dart';
import 'error_screen.dart';
import 'missing_keys_screen.dart';
import 'youtube_settings.dart';

/// Leading icon of a settings row: plain in Material and One UI, a coloured
/// rounded square (iOS Settings look) in the Apple style.
Widget settingsLeadingIcon(BuildContext context, IconData icon) {
  if (!context.isApple) return Icon(icon);
  const palette = [
    Color(0xFFFF3B30),
    Color(0xFFFF9500),
    Color(0xFF34C759),
    Color(0xFF007AFF),
    Color(0xFF5856D6),
    Color(0xFFAF52DE),
    Color(0xFF8E8E93),
    Color(0xFF30B0C7),
  ];
  return AppleIconSquare(icon, color: palette[icon.codePoint % palette.length]);
}

/// The device music settings, opened from the Sources group of Settings.
class DeviceMusicSettingsScreen extends StatelessWidget {
  const DeviceMusicSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppleScrollPage(
      title: 'On this device',
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            const SizedBox(height: 8),
            DeviceMusicSettingsGroup(
              leadingFor: (icon) => settingsLeadingIcon(context, icon),
            ),
          ]),
        ),
      ],
    );
  }
}

/// The YouTube Music settings, opened from the Sources group of Settings.
class YouTubeSettingsScreen extends StatelessWidget {
  const YouTubeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppleScrollPage(
      title: 'YouTube Music',
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            const SizedBox(height: 8),
            YouTubeSettingsGroup(
              leadingFor: (icon) => settingsLeadingIcon(context, icon),
            ),
          ]),
        ),
      ],
    );
  }
}

/// Full-screen Telegram sign-in, pushed from Settings while Telegram is off.
///
/// It follows the auth state through the login steps and the chat picker.
/// Telegram is switched on once the account is signed in, so the library
/// behind this screen switches to the Telegram one; the screen then closes
/// when the chat picker closes, or at once if sources were chosen before.
class TelegramConnectScreen extends ConsumerStatefulWidget {
  const TelegramConnectScreen({super.key});

  @override
  ConsumerState<TelegramConnectScreen> createState() =>
      _TelegramConnectScreenState();
}

class _TelegramConnectScreenState extends ConsumerState<TelegramConnectScreen> {
  @override
  void initState() {
    super.initState();
    // Already signed in (Telegram was turned off earlier): switch it on now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _enableWhenReady(ref.read(authStateProvider));
    });
  }

  /// Switches Telegram on once the account is signed in. Before that, the
  /// login steps run here and Telegram stays off.
  void _enableWhenReady(AsyncValue<AuthState> auth) {
    if (auth.value is! AuthReady || ref.read(telegramOnProvider)) return;
    unawaited(ref.read(telegramEnabledProvider.notifier).set(true));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, next) => _enableWhenReady(next));
    final auth = ref.watch(authStateProvider);
    return auth.when(
      loading: () => const ConnectingScreen(),
      error: (e, _) => ErrorScreen(
        title: 'Could not reach Telegram',
        message: friendlyError(e),
        onRetry: () => ref.invalidate(authStateProvider),
        secondaryActions: telegramEscapeActions(),
      ),
      data: (state) => switch (state) {
        AuthInitializing() => const ConnectingScreen(),
        AuthMissingApiKeys() => const MissingKeysScreen(),
        AuthWaitPhone() ||
        AuthWaitCode() ||
        AuthWaitPassword() ||
        AuthWaitOtherDevice() => LoginScreen(state: state),
        AuthUnsupported(:final message) => ErrorScreen(
          title: 'Sign-in not possible',
          message: message,
          secondaryActions: telegramEscapeActions(),
        ),
        AuthReady() => const _SignedInStep(),
        AuthLoggingOut() => const SplashScreen(label: 'Signing out…'),
        AuthClosed() => ErrorScreen(
          title: 'Telegram session closed',
          message: 'Your Telegram sign-in ended. Sign in again to continue.',
          retryLabel: 'Sign in again',
          onRetry: () => ref.invalidate(authStateProvider),
          secondaryActions: telegramEscapeActions(),
        ),
      },
    );
  }
}

/// After sign-in: the chat picker when no source chat is chosen yet, otherwise
/// nothing to do but close.
class _SignedInStep extends ConsumerWidget {
  const _SignedInStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sessionStartProvider);
    final sources = ref.watch(sourceChatsProvider);
    return sources.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => SlowLoadingScreen(
        label: 'Loading your chats…',
        onRetry: () => ref.invalidate(sourceChatsProvider),
      ),
      error: (e, _) => ErrorScreen(
        title: 'Could not open your chats',
        message: friendlyError(e),
        onRetry: () => ref.invalidate(sourceChatsProvider),
      ),
      data: (list) => list.isEmpty && !ref.watch(chatPickerSkippedProvider)
          ? const ChatPickerScreen(onboarding: true)
          : _CloseWhenDone(),
    );
  }
}

class _CloseWhenDone extends StatefulWidget {
  const _CloseWhenDone();

  @override
  State<_CloseWhenDone> createState() => _CloseWhenDoneState();
}

class _CloseWhenDoneState extends State<_CloseWhenDone> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Navigator.canPop(context)) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) => const SplashScreen();
}
