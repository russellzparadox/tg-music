import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../util/errors.dart';
import 'expressive_loader.dart';
import 'list_skeleton.dart';
import 'message_view.dart';

/// Renders an [AsyncValue] as spinner, error with optional retry, or [builder].
/// Keeps showing the previous data while a provider reloads.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.skeleton = false,
    this.topInset = 0,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;

  /// Show placeholder rows instead of the spinner while loading a list.
  final bool skeleton;

  /// Space kept clear above the loading and error states (a floating glass
  /// header, Apple style). The data builder handles its own inset.
  final double topInset;

  @override
  Widget build(BuildContext context) {
    Widget inset(Widget w) => topInset > 0
        ? Padding(
            padding: EdgeInsets.only(top: topInset),
            child: w,
          )
        : w;
    return value.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => inset(
        skeleton
            ? const ListSkeleton()
            : const Center(child: ExpressiveLoader(size: 56)),
      ),
      error: (e, _) => inset(
        MessageView(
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
      ),
      data: builder,
    );
  }
}
