import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/device_music_providers.dart';
import '../../state/sources_providers.dart';
import '../../state/youtube_providers.dart';
import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import '../widgets/brand_mark.dart';
import 'source_pages.dart';

/// First launch, before anything is chosen: the app works as a local media
/// player, and Telegram and YouTube Music are optional extras.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  bool _youtube = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _youtube = ref.read(youTubeEnabledProvider);
  }

  /// Local-only: device music on (asks for the permission), Telegram off. The
  /// library opens as soon as Telegram is switched off, since the root gate
  /// then shows it.
  Future<void> _useDevice() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final result = await ref
          .read(deviceMusicServiceProvider)
          .rescan(askPermission: true);
      if (result.ok) {
        await ref.read(deviceMusicEnabledProvider.notifier).set(true);
      } else {
        messenger?.showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Allow access to music on this phone to find your songs. '
              'You can scan again from the library.',
            ),
          ),
        );
      }
      await ref.read(youTubeEnabledProvider.notifier).set(_youtube);
      await ref.read(telegramEnabledProvider.notifier).set(false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Telegram on: the root gate then shows the existing sign-in flow.
  Future<void> _connectTelegram() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(youTubeEnabledProvider.notifier).set(_youtube);
      await ref.read(telegramEnabledProvider.notifier).set(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final apple = context.apple;
    final oneUi = context.oneUi;
    final background = apple?.groupedBackground ?? scheme.surface;
    final muted = apple?.secondaryLabel ?? scheme.onSurfaceVariant;
    final radius = apple != null
        ? 12.0
        : oneUi != null
        ? 24.0
        : 16.0;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
    );

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 32, 16, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: MediaQuery.sizeOf(context).height - 96,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: BrandMark(size: 88)),
                const SizedBox(height: 20),
                Text(
                  'TG Music',
                  textAlign: TextAlign.center,
                  style: apple != null
                      ? theme.textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: apple.label,
                        )
                      : theme.textTheme.headlineLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'A music player for the songs on your phone. '
                  'Telegram and YouTube Music are optional extras.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: muted),
                ),
                const SizedBox(height: 32),
                FilledButton(
                  key: const ValueKey('welcome-use-device'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: shape,
                    backgroundColor: apple?.accent,
                    foregroundColor: apple != null ? Colors.white : null,
                  ),
                  onPressed: _busy ? null : _useDevice,
                  child: const Text('Use music on this phone'),
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  key: const ValueKey('welcome-connect-telegram'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    shape: shape,
                  ),
                  onPressed: _busy ? null : _connectTelegram,
                  child: const Text('Connect Telegram'),
                ),
                const SizedBox(height: 24),
                Material(
                  color: apple?.groupedCell ?? scheme.surfaceContainerLow,
                  shape: shape,
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    key: const ValueKey('welcome-youtube'),
                    shape: shape,
                    secondary: settingsLeadingIcon(
                      context,
                      Icons.play_circle_outline_rounded,
                    ),
                    title: const Text('YouTube Music'),
                    subtitle: const Text(
                      'Search and play songs from YouTube Music. You can change this later.',
                    ),
                    value: _youtube,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _youtube = v),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
