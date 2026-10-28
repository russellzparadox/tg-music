import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../ui/widgets/apple_list.dart';
import 'donate_config.dart';
import 'support_providers.dart';

/// Donations in crypto (USDT / USDC) and the supporter code field. Ads are
/// removed for supporters.
const MethodChannel _linksChannel = MethodChannel(
  'com.amirhosin.tg_music/links',
);

class SupportScreen extends ConsumerStatefulWidget {
  const SupportScreen({super.key});

  @override
  ConsumerState<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends ConsumerState<SupportScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // The button follows the field: an empty code can't be submitted.
    _code.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _redeem() async {
    if (_checking || _code.text.trim().isEmpty) return;
    setState(() {
      _checking = true;
      _error = null;
    });
    final result = await ref
        .read(supporterProvider.notifier)
        .redeem(_code.text);
    if (!mounted) return;
    if (result == RedeemResult.accepted) {
      _code.clear();
      setState(() => _checking = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Thanks for supporting! Ads are off.')),
      );
    } else {
      setState(() {
        _checking = false;
        _error = "That code isn't valid. Check it and try again.";
      });
    }
  }

  Future<void> _openClaimPage(String url) async {
    var opened = false;
    try {
      opened =
          await _linksChannel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('Could not open the link')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wallets = ref.watch(donateWalletsProvider);
    final claimUrl = ref.watch(donateClaimUrlProvider);
    final supporter = ref.watch(supporterProvider);
    return AppleScrollPage(
      title: 'Support the app',
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              if (wallets.isNotEmpty) ...[
                Text(
                  'TG Music is free. Donations keep it free and remove the ads '
                  'in the player. Donate in crypto only: send USDT or USDC on '
                  'the network shown for each address.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 16),
              ],
              if (supporter.active)
                Card(
                  margin: const EdgeInsets.only(bottom: 16),
                  color: theme.colorScheme.primaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.favorite_rounded),
                    title: const Text('Thanks for supporting!'),
                    subtitle: Text(
                      supporter.label == null
                          ? 'Ads are off on this phone.'
                          : 'Ads are off on this phone, ${supporter.label}.',
                    ),
                  ),
                ),
              for (final w in wallets) _WalletCard(wallet: w),
              if (!supporter.active) ..._codeBlock(theme, claimUrl),
            ]),
          ),
        ),
      ],
    );
  }

  /// "Already donated?": the supporter code entry. Hidden once a code is
  /// accepted.
  List<Widget> _codeBlock(ThemeData theme, String claimUrl) => [
    const SizedBox(height: 8),
    Text('Already donated?', style: theme.textTheme.titleMedium),
    const SizedBox(height: 4),
    const Text('Enter the supporter code you received to turn ads off.'),
    if (claimUrl.isNotEmpty) ...[
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          icon: const Icon(Icons.open_in_new_rounded),
          label: const Text('Already donated? Get your code'),
          onPressed: () => _openClaimPage(claimUrl),
        ),
      ),
    ],
    const SizedBox(height: 8),
    TextField(
      controller: _code,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      decoration: InputDecoration(
        labelText: 'Supporter code',
        hintText: 'TGM1-...',
        errorText: _error,
        border: const OutlineInputBorder(),
      ),
      onSubmitted: (_) => _redeem(),
    ),
    const SizedBox(height: 8),
    Align(
      alignment: AlignmentDirectional.centerEnd,
      child: FilledButton(
        onPressed: _checking || _code.text.trim().isEmpty ? null : _redeem,
        child: _checking
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Check code'),
      ),
    ),
    const SizedBox(height: 16),
  ];
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({required this.wallet});

  final DonateWallet wallet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              wallet.coin,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(wallet.network, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: theme.colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Send only ${wallet.coin} on ${wallet.network}. Money '
                      "sent on any other network is lost and can't be "
                      'recovered.',
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: QrImageView(
                  data: wallet.address,
                  size: 180,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(
              wallet.address,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
            if (wallet.memo != null) ...[
              const SizedBox(height: 8),
              Text('Memo (required): ${wallet.memo}'),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy address'),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  await Clipboard.setData(ClipboardData(text: wallet.address));
                  messenger?.showSnackBar(
                    const SnackBar(content: Text('Address copied')),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
