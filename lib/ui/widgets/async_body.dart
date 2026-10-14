import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/errors.dart';
import 'expressive_loader.dart';
import 'message_view.dart';

/// Renders an [AsyncValue] as spinner, error with optional retry, or [builder].
/// Keeps showing the previous data while a provider reloads.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => const Center(child: ExpressiveLoader(size: 56)),
      error: (e, _) => MessageView(
        icon: Icons.error_outline,
        title: 'Could not load this',
        message: friendlyError(e),
        action: onRetry == null
            ? null
            : OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
      ),
      data: builder,
    );
  }
}
