import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/state/storage_providers.dart';
import 'package:tg_music/support/donate_config.dart';
import 'package:tg_music/support/support_providers.dart';
import 'package:tg_music/support/support_screen.dart';

const _address = '0x3677eBE35E671BF23A4c7dFA4995D7Be7B55e078';

const _wallets = [
  DonateWallet(
    coin: 'USDT',
    network: 'BNB Smart Chain (BEP20)',
    address: _address,
  ),
  DonateWallet(
    coin: 'USDC',
    network: 'Ethereum (ERC20)',
    address: _address,
    memo: 'tg-music',
  ),
];

class _FixedClaimUrl extends DonateClaimUrlNotifier {
  _FixedClaimUrl(this.url);
  final String url;
  @override
  String build() => url;
}

class _FixedWallets extends DonateWalletsNotifier {
  @override
  List<DonateWallet> build() => _wallets;
}

Future<void> _pump(WidgetTester tester, {String claimUrl = ''}) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        donateWalletsProvider.overrideWith(_FixedWallets.new),
        donateClaimUrlProvider.overrideWith(() => _FixedClaimUrl(claimUrl)),
      ],
      child: const MaterialApp(home: SupportScreen()),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'one card per wallet: coin and network in large text, the warning, and a QR code',
    (tester) async {
      await _pump(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('USDT'), findsOneWidget);
      expect(find.text('BNB Smart Chain (BEP20)'), findsOneWidget);
      expect(find.text('USDC'), findsOneWidget);
      expect(find.text('Ethereum (ERC20)'), findsOneWidget);
      expect(
        find.text(
          'Send only USDT on BNB Smart Chain (BEP20). Other networks lose the money.',
        ),
        findsOneWidget,
      );
      expect(find.byType(QrImageView), findsNWidgets(2));
      expect(find.text(_address), findsNWidgets(2));
      expect(find.text('Memo (required): tg-music'), findsOneWidget);
    },
  );

  testWidgets('copy puts the exact address on the clipboard and says so', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Copy address').first);
    await tester.pump();
    expect(copied, _address);
    expect(find.text('Address copied'), findsOneWidget);
  });

  testWidgets('a wrong code says it is not valid and nothing changes', (
    tester,
  ) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField), 'TGM1-NOPE-NOPE');
    await tester.tap(find.text('Check code'));
    await tester.pumpAndSettle();
    expect(
      find.text("That code isn't valid. Check it and try again."),
      findsOneWidget,
    );
    expect(find.text('Thanks for supporting!'), findsNothing);
  });

  testWidgets('no claim button without a claimUrl', (tester) async {
    await _pump(tester);
    expect(find.text('Already donated? Get your code'), findsNothing);
  });

  testWidgets('the claim button opens the url in the browser', (tester) async {
    String? opened;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.amirhosin.tg_music/links'),
      (call) async {
        opened = (call.arguments as Map)['url'] as String?;
        return true;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.amirhosin.tg_music/links'),
        null,
      ),
    );
    await _pump(tester, claimUrl: 'https://claim.example/');
    await tester.tap(find.text('Already donated? Get your code'));
    await tester.pump();
    expect(opened, 'https://claim.example/');
  });
}
