import 'package:flutter/material.dart';

import '../widgets/expressive_loader.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.music_note, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('TG Music', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 24),
            if (label != null) ...[
              Text(label!, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
            ],
            const ExpressiveLoader(size: 56),
          ],
        ),
      ),
    );
  }
}
