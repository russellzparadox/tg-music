import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';
import '../../state/sources_providers.dart';

const _apiUrl = 'https://my.telegram.org';
const _runCommand = 'flutter run --dart-define-from-file=dart_defines.json';

/// Shown when the build has no Telegram api_id / api_hash. The steps for
/// setting the keys up are for developers, so they appear in debug builds
/// only; everyone else gets plain copy and a way out.
class MissingKeysScreen extends ConsumerWidget {
  const MissingKeysScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Icon(
              Icons.key_outlined,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'Telegram is not set up in this build',
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            Text(
              'This build has no Telegram connection set up. Install a build '
              'that includes it, or use music on this phone.',
              style: theme.textTheme.bodyLarge?.copyWith(color: muted),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey('missing-keys-use-device'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () =>
                  ref.read(telegramEnabledProvider.notifier).set(false),
              child: const Text('Use music on this phone'),
            ),
            if (kDebugMode) ...[
              const SizedBox(height: 32),
              const _DeveloperSetup(),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  key: const ValueKey('missing-keys-retry'),
                  // Re-checks the keys once they are in the build.
                  onPressed: () => ref.invalidate(authStateProvider),
                  child: const Text("I've added the keys"),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The developer steps for supplying api_id and api_hash (debug builds only).
class _DeveloperSetup extends StatelessWidget {
  const _DeveloperSetup();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('For developers', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        const _Step(
          number: 1,
          text: 'Open my.telegram.org and sign in with your phone number.',
        ),
        const _Step(
          number: 2,
          text: 'Go to "API development tools" and create an application.',
        ),
        const _Step(number: 3, text: 'Copy the api_id and api_hash values.'),
        const _Step(
          number: 4,
          text: 'Put them in dart_defines.json (see dart_defines.example.json), then run:',
        ),
        const SizedBox(height: 8),
        Card.filled(
          child: Padding(
            padding: const EdgeInsets.only(
              left: 16,
              top: 8,
              bottom: 8,
              right: 4,
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    _runCommand,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy command',
                  icon: const Icon(Icons.copy),
                  onPressed: () =>
                      Clipboard.setData(const ClipboardData(text: _runCommand)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () =>
                Clipboard.setData(const ClipboardData(text: _apiUrl)),
            icon: const Icon(Icons.copy),
            label: const Text('Copy my.telegram.org link'),
          ),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: theme.colorScheme.primaryContainer,
            child: Text(
              '$number',
              style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
