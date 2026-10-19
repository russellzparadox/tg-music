import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/appearance_providers.dart';
import '../state/background.dart';
import '../state/cover_loader_providers.dart';
import '../state/lyrics_providers.dart';
import '../state/providers.dart';
import '../state/ui_providers.dart';
import '../scrobble/lastfm_providers.dart';
import '../telegram/auth_service.dart';
import 'screens/chat_picker_screen.dart';
import 'screens/error_screen.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/missing_keys_screen.dart';
import 'screens/splash_screen.dart';
import 'theme/app_theme.dart';
import 'theme/system_bars.dart';
import 'util/errors.dart';
import 'widgets/glass/effects_scope.dart';

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Pure black is a Material dark-mode option; Apple dark is already black.
    final pureBlack = ref.watch(blackThemeProvider);
    final apple = ref.watch(appStyleProvider) == AppStyle.apple;
    final themeMode = ref.watch(themeModeProvider);
    final effects = ref.watch(effectsLevelProvider);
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
            schemes[Brightness.light] ??
            AppTheme.fallbackScheme(Brightness.light);
        final dark =
            schemes[Brightness.dark] ??
            AppTheme.fallbackScheme(Brightness.dark);
        return MaterialApp(
          title: 'TG Music',
          debugShowCheckedModeBanner: false,
          theme: apple
              ? AppTheme.buildApple(Brightness.light)
              : AppTheme.build(light),
          darkTheme: apple
              ? AppTheme.buildApple(Brightness.dark)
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

/// Picks the first screen from the Telegram auth state.
class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authStateProvider);
    return auth.when(
      loading: () => const SplashScreen(),
      error: (e, _) => ErrorScreen(
        title: 'Could not reach Telegram',
        message: friendlyError(e),
      ),
      data: (state) => switch (state) {
        AuthInitializing() => const SplashScreen(),
        AuthMissingApiKeys() => const MissingKeysScreen(),
        AuthWaitPhone() ||
        AuthWaitCode() ||
        AuthWaitPassword() ||
        AuthWaitOtherDevice() => LoginScreen(state: state),
        AuthUnsupported(:final message) => ErrorScreen(
          title: 'Sign-in not possible',
          message: message,
        ),
        AuthReady() => const _ReadyGate(),
        AuthLoggingOut() => const SplashScreen(label: 'Signing out…'),
        AuthClosed() => const ErrorScreen(
          title: 'Telegram session closed',
          message: 'Restart the app to continue.',
        ),
      },
    );
  }
}

/// Logged in: first run goes to the chat picker, otherwise the library.
class _ReadyGate extends ConsumerWidget {
  const _ReadyGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sessionStartProvider);
    ref.watch(backgroundServicesProvider);
    ref.watch(coverAutoLoaderProvider);
    ref.watch(lyricsPrefetchProvider);
    // Last.fm scrobbling runs for as long as the library is open.
    ref.watch(lastfmScrobblerProvider);
    final sources = ref.watch(sourceChatsProvider);
    return sources.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => const SplashScreen(label: 'Loading your library…'),
      error: (e, _) => ErrorScreen(
        title: 'Could not open your library',
        message: friendlyError(e),
        onRetry: () => ref.invalidate(sourceChatsProvider),
      ),
      data: (list) => list.isEmpty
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
