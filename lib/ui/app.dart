import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/appearance_providers.dart';
import '../state/background.dart';
import '../state/cover_loader_providers.dart';
import '../state/device_music_providers.dart';
import '../state/lyrics_providers.dart';
import '../state/providers.dart';
import '../state/ui_providers.dart';
import '../scrobble/lastfm_providers.dart';
import '../state/sources_providers.dart';
import '../telegram/auth_service.dart';
import 'screens/chat_picker_screen.dart';
import 'screens/error_screen.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/missing_keys_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/welcome_screen.dart';
import 'widgets/connection_notice.dart';
import 'theme/app_theme.dart';
import '../state/youtube_providers.dart';
import 'theme/system_bars.dart';
import 'util/errors.dart';
import 'widgets/glass/effects_scope.dart';

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps YouTube radio (autoplay) running whatever screen is open.
    ref.watch(ytRadioProvider);
    // Pure black is a Material dark-mode option; Apple and One UI dark are
    // already black.
    final pureBlack = ref.watch(blackThemeProvider);
    final style = ref.watch(appStyleProvider);
    final apple = style == AppStyle.apple;
    final oneUi = style == AppStyle.oneUi;
    final themeMode = ref.watch(themeModeProvider);
    final effects = ref.watch(effectsLevelProvider);
    // System accent: the phone's Material You primary. Material reads it by
    // default (the seed when the phone has none); Apple and One UI take it
    // only when chosen, replacing their own accent.
    final useSystem =
        ref.watch(effectiveAccentSourceProvider) == AccentSource.system;
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // dynamic_color returns material_ui's ColorScheme, not Flutter's, so
        // copy its roles across. Missing brightness falls back to a seed.
        final schemes = <Brightness, ColorScheme>{};
        for (final (brightness, dyn) in [
          (Brightness.light, lightDynamic),
          (Brightness.dark, darkDynamic),
        ]) {
          if (dyn == null) continue;
          schemes[brightness] = ColorScheme(
            brightness: brightness,
            primary: dyn.primary,
            onPrimary: dyn.onPrimary,
            primaryContainer: dyn.primaryContainer,
            onPrimaryContainer: dyn.onPrimaryContainer,
            secondary: dyn.secondary,
            onSecondary: dyn.onSecondary,
            secondaryContainer: dyn.secondaryContainer,
            onSecondaryContainer: dyn.onSecondaryContainer,
            tertiary: dyn.tertiary,
            onTertiary: dyn.onTertiary,
            tertiaryContainer: dyn.tertiaryContainer,
            onTertiaryContainer: dyn.onTertiaryContainer,
            error: dyn.error,
            onError: dyn.onError,
            errorContainer: dyn.errorContainer,
            onErrorContainer: dyn.onErrorContainer,
            surface: dyn.surface,
            onSurface: dyn.onSurface,
            onSurfaceVariant: dyn.onSurfaceVariant,
            outline: dyn.outline,
            outlineVariant: dyn.outlineVariant,
            surfaceTint: dyn.surfaceTint,
            surfaceContainerLowest: dyn.surfaceContainerLowest,
            surfaceContainerLow: dyn.surfaceContainerLow,
            surfaceContainer: dyn.surfaceContainer,
            surfaceContainerHigh: dyn.surfaceContainerHigh,
            surfaceContainerHighest: dyn.surfaceContainerHighest,
            inverseSurface: dyn.inverseSurface,
            onInverseSurface: dyn.onInverseSurface,
            inversePrimary: dyn.inversePrimary,
          );
        }
        final light =
            (useSystem ? schemes[Brightness.light] : null) ??
            AppTheme.fallbackScheme(Brightness.light);
        final dark =
            (useSystem ? schemes[Brightness.dark] : null) ??
            AppTheme.fallbackScheme(Brightness.dark);
        return MaterialApp(
          title: 'TG Music',
          debugShowCheckedModeBanner: false,
          theme: oneUi
              ? AppTheme.buildOneUi(
                  Brightness.light,
                  accent: useSystem ? lightDynamic?.primary : null,
                )
              : apple
              ? AppTheme.buildApple(
                  Brightness.light,
                  accent: useSystem ? lightDynamic?.primary : null,
                )
              : AppTheme.build(light),
          darkTheme: oneUi
              ? AppTheme.buildOneUi(
                  Brightness.dark,
                  accent: useSystem ? darkDynamic?.primary : null,
                )
              : apple
              ? AppTheme.buildApple(
                  Brightness.dark,
                  accent: useSystem ? darkDynamic?.primary : null,
                )
              : AppTheme.build(pureBlack ? AppTheme.toBlack(dark) : dark),
          themeMode: themeMode,
          scrollBehavior: apple ? const _AppleScrollBehavior() : null,
          builder: (context, child) => SystemBars(
            child: EffectsScope(
              level: effects,
              child: child ?? const SizedBox(),
            ),
          ),
          home: const RootGate(),
        );
      },
    );
  }
}

/// Picks the first screen: Welcome until the user chooses (first launch), the
/// library straight away when Telegram is off (TDLib is never started), and
/// the Telegram sign-in flow when Telegram is on.
class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(telegramEnabledProvider);
    if (choice == null) return const WelcomeScreen();
    if (!choice) return const _LibraryGate();
    return const _TelegramGate();
  }
}

/// Telegram off: the library, with device and YouTube songs. Nothing here
/// reads the Telegram providers.
class _LibraryGate extends ConsumerWidget {
  const _LibraryGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(backgroundServicesProvider);
    ref.watch(lyricsPrefetchProvider);
    // Last.fm scrobbling runs for as long as the library is open.
    ref.watch(lastfmScrobblerProvider);
    return const HomeScreen();
  }
}

/// Telegram failed to connect but music on this phone is on: the library
/// opens with a dismissible note. Telegram songs are simply missing until it
/// connects, so the library never reads a Telegram provider here.
class _LibraryWithOfflineBanner extends StatefulWidget {
  const _LibraryWithOfflineBanner();

  @override
  State<_LibraryWithOfflineBanner> createState() =>
      _LibraryWithOfflineBannerState();
}

class _LibraryWithOfflineBannerState extends State<_LibraryWithOfflineBanner> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const _LibraryGate(),
        if (!_dismissed)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Card.filled(
                  margin: EdgeInsets.zero,
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      const Icon(Icons.cloud_off_outlined),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Telegram unavailable, showing music on this phone',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Dismiss',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _dismissed = true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Telegram on. A remembered session opens the library from the local
/// database at once, while TDLib connects in the background: only a login
/// step TDLib reports (phone, code, password, other device) shows a sign-in
/// screen. Without a remembered session, the first sign-in waits for TDLib.
class _TelegramGate extends ConsumerWidget {
  const _TelegramGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hadSession = ref.watch(telegramSessionReadyProvider);
    // Starts TDLib (in the background when a session is remembered).
    final auth = ref.watch(authStateProvider);
    ref.listen(authStateProvider, (_, next) {
      if (next.value is AuthReady) {
        unawaited(ref.read(telegramSessionReadyProvider.notifier).markReady());
      }
    });
    final state = auth.value;
    if (state is AuthWaitPhone ||
        state is AuthWaitCode ||
        state is AuthWaitPassword ||
        state is AuthWaitOtherDevice) {
      return LoginScreen(state: state!);
    }
    if (hadSession) {
      if (state is AuthUnsupported) {
        return ErrorScreen(
          title: 'Sign-in not possible',
          message: state.message,
          secondaryActions: telegramEscapeActions(),
        );
      }
      return const _ReadyGate();
    }
    final deviceOn = ref.watch(deviceMusicEnabledProvider);
    return auth.when(
      loading: () => const ConnectingScreen(),
      error: (e, _) => deviceOn
          // Music on this phone needs no Telegram: keep the library open.
          ? const _LibraryWithOfflineBanner()
          : ErrorScreen(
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
        AuthReady() => const _ReadyGate(),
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

/// Logged in with Telegram on: first run goes to the chat picker, otherwise
/// the library.
class _ReadyGate extends ConsumerWidget {
  const _ReadyGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sessionStartProvider);
    ref.watch(backgroundServicesProvider);
    ref.watch(telegramBackgroundProvider);
    ref.watch(coverAutoLoaderProvider);
    ref.watch(lyricsPrefetchProvider);
    // Last.fm scrobbling runs for as long as the library is open.
    ref.watch(lastfmScrobblerProvider);
    final sources = ref.watch(sourceChatsProvider);
    return sources.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => SlowLoadingScreen(
        label: 'Loading your library…',
        onRetry: () => ref.invalidate(sourceChatsProvider),
      ),
      error: (e, _) => ErrorScreen(
        title: 'Could not open your library',
        message: friendlyError(e),
        onRetry: () => ref.invalidate(sourceChatsProvider),
      ),
      data: (list) => list.isEmpty && !ref.watch(chatPickerSkippedProvider)
          ? const ChatPickerScreen(onboarding: true)
          : const HomeScreen(),
    );
  }
}

/// Apple style scrolling: iOS rubber-band overscroll (which also drives the
/// stretchy detail headers) and no Material glow.
class _AppleScrollBehavior extends MaterialScrollBehavior {
  const _AppleScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
