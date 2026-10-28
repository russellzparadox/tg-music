import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/sources_providers.dart';
import '../../state/telegram_connection_providers.dart';
import '../screens/proxy_settings_screen.dart';

/// How long the connection may take before the blocked-network hint shows.
const connectionHintDelay = Duration(seconds: 15);

/// The status line for a connection state, or null when connected.
String? connectionStatusLabel(TgConnection s) => switch (s) {
  TgConnection.ready => null,
  TgConnection.waitingForNetwork => 'Waiting for network…',
  TgConnection.connectingToProxy => 'Connecting through the proxy…',
  TgConnection.updating => 'Updating…',
  _ => 'Connecting to Telegram…',
};

/// A small status line for the connection, and after [connectionHintDelay] a
/// hint that Telegram may be blocked, with the proxy settings and a way to
/// use the app without Telegram. Shown on the sign-in screens.
class ConnectionNotice extends ConsumerStatefulWidget {
  const ConnectionNotice({super.key});

  @override
  ConsumerState<ConnectionNotice> createState() => _ConnectionNoticeState();
}

class _ConnectionNoticeState extends ConsumerState<ConnectionNotice> {
  Timer? _timer;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(connectionHintDelay, () {
      if (mounted) setState(() => _late = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _useWithoutTelegram() async {
    await ref.read(telegramEnabledProvider.notifier).set(false);
    if (mounted && Navigator.canPop(context)) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(telegramConnectionProvider);
    final label = connectionStatusLabel(status);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    if (label == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          key: const ValueKey('connection-status'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
        ),
        if (_late) ...[
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('connection-hint'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Telegram may be blocked on this network. Turn on a VPN or add a proxy.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ProxySettingsScreen(),
                        ),
                      ),
                      child: const Text('Proxy settings'),
                    ),
                    TextButton(
                      onPressed: _useWithoutTelegram,
                      child: const Text('Use without Telegram'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Shown while TDLib starts and reports no login step yet: the brand, the
/// connection status and, when slow, the blocked-network hint.
class ConnectingScreen extends StatelessWidget {
  const ConnectingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ProxySettingsScreen(),
              ),
            ),
            child: const Text('Proxy'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Text(
                  'TG Music',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 24),
                const ConnectionNotice(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The ways out of a Telegram error screen: the proxy settings and using the
/// app without Telegram. For [ErrorScreen.secondaryActions].
List<Widget> telegramEscapeActions() => const [_TelegramEscapeButtons()];

class _TelegramEscapeButtons extends ConsumerWidget {
  const _TelegramEscapeButtons();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const ProxySettingsScreen(),
            ),
          ),
          child: const Text('Proxy settings'),
        ),
        TextButton(
          onPressed: () async {
            final nav = Navigator.of(context);
            await ref.read(telegramEnabledProvider.notifier).set(false);
            if (nav.mounted && nav.canPop()) nav.pop();
          },
          child: const Text('Use without Telegram'),
        ),
      ],
    );
  }
}
