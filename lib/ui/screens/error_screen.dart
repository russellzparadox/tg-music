import 'dart:async';

import 'package:flutter/material.dart';

import 'splash_screen.dart';

/// Full-screen failure page, used for startup errors and fatal session states.
class ErrorScreen extends StatelessWidget {
  const ErrorScreen({
    super.key,
    this.title = 'Something went wrong',
    this.message,
    this.onRetry,
    this.retryLabel = 'Retry',
    this.secondaryActions = const [],
  });

  final String title;
  final String? message;
  final VoidCallback? onRetry;
  final String retryLabel;

  /// Extra ways out (for example proxy settings), shown under Retry.
  final List<Widget> secondaryActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 56,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                if (message != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    message!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                if (onRetry != null) ...[
                  const SizedBox(height: 24),
                  FilledButton(onPressed: onRetry, child: Text(retryLabel)),
                ],
                if (secondaryActions.isNotEmpty) ...[
                  SizedBox(height: onRetry != null ? 12 : 24),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: secondaryActions,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A loading splash that, after [slowAfter], says the load is taking longer
/// than usual and offers a Retry button, so a stuck load has a way out.
class SlowLoadingScreen extends StatefulWidget {
  const SlowLoadingScreen({
    super.key,
    required this.label,
    required this.onRetry,
    this.slowAfter = const Duration(seconds: 15),
  });

  final String label;
  final VoidCallback onRetry;
  final Duration slowAfter;

  @override
  State<SlowLoadingScreen> createState() => _SlowLoadingScreenState();
}

class _SlowLoadingScreenState extends State<SlowLoadingScreen> {
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.slowAfter, () {
      if (mounted) setState(() => _slow = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_slow) return SplashScreen(label: widget.label);
    return Stack(
      fit: StackFit.expand,
      children: [
        SplashScreen(label: 'This is taking longer than usual'),
        Positioned(
          left: 24,
          right: 24,
          bottom: 48,
          child: Center(
            child: FilledButton(
              key: const ValueKey('slow-loading-retry'),
              onPressed: widget.onRetry,
              child: const Text('Retry'),
            ),
          ),
        ),
      ],
    );
  }
}
