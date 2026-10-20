import 'package:flutter/material.dart';

import '../../../youtube/innertube/innertube_client.dart';

/// A YouTube list that failed: the friendly reason (when the error has one)
/// and a Retry button. Used by Home and Search, so neither can sit loading.
class YtFailedView extends StatelessWidget {
  const YtFailedView({super.key, required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final e = error;
    final message = e is YtException
        ? e.message
        : 'Check your connection and try again.';
    return _StatusBody(
      icon: Icons.cloud_off_rounded,
      title: "YouTube Music couldn't load",
      message: message,
      onRetry: onRetry,
    );
  }
}

/// A YouTube list that answered with nothing usable (for example, a layout
/// the app does not read). Says so, with Retry, instead of an endless loader.
class YtNothingView extends StatelessWidget {
  const YtNothingView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _StatusBody(
    icon: Icons.music_off_rounded,
    title: 'YouTube returned nothing',
    message: 'The page came back empty. Try again in a moment.',
    onRetry: onRetry,
  );
}

/// Compact and centred, so it fits a fixed-height slot on Home (about 200 px)
/// without clipping its button.
class _StatusBody extends StatelessWidget {
  const _StatusBody({
    required this.icon,
    required this.title,
    required this.message,
    required this.onRetry,
  });

  final IconData icon;
  final String title;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: muted),
            const SizedBox(height: 8),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}
