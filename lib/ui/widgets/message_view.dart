import 'package:flutter/material.dart';

import '../theme/apple_style.dart';

/// Centered empty / error state with an icon, title and optional text and action.
class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apple = context.apple;
    final muted = apple?.secondaryLabel ?? theme.colorScheme.onSurfaceVariant;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Apple style: a lighter glyph and a larger, bolder title.
            Icon(
              icon,
              size: apple == null ? 48 : 44,
              color: apple?.tertiaryLabel ?? muted,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: apple == null
                  ? theme.textTheme.titleMedium
                  : theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}
