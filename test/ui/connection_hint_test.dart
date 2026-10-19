import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/ui/screens/proxy_settings_screen.dart';
import 'package:tg_music/ui/widgets/connection_notice.dart';

import '../support/fake_td.dart';

class _Connection extends TelegramConnectionNotifier {
  _Connection(this.value);
  final TgConnection value;

  @override
  TgConnection build() => value;
}

Future<void> _pump(WidgetTester tester, TgConnection connection) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        telegramConnectionProvider.overrideWith(() => _Connection(connection)),
        tdSenderProvider.overrideWithValue(FakeTd()),
      ],
      child: MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const ConnectingScreen(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  test('the hint waits fifteen seconds', () {
    expect(connectionHintDelay, const Duration(seconds: 15));
  });

  test('the status line names each connection state', () {
    expect(connectionStatusLabel(TgConnection.ready), isNull);
    expect(
      connectionStatusLabel(TgConnection.waitingForNetwork),
      'Waiting for network…',
    );
    expect(
      connectionStatusLabel(TgConnection.connectingToProxy),
      'Connecting through the proxy…',
    );
    expect(connectionStatusLabel(TgConnection.updating), 'Updating…');
    expect(
      connectionStatusLabel(TgConnection.unknown),
      'Connecting to Telegram…',
    );
  });

  testWidgets('no hint before fifteen seconds, the hint after', (tester) async {
    await _pump(tester, TgConnection.waitingForNetwork);

    expect(find.text('Waiting for network…'), findsOneWidget);
    expect(find.byKey(const ValueKey('connection-hint')), findsNothing);

    await tester.pump(const Duration(seconds: 14));
    expect(find.byKey(const ValueKey('connection-hint')), findsNothing);

    await tester.pump(const Duration(milliseconds: 1100));
    expect(find.byKey(const ValueKey('connection-hint')), findsOneWidget);
    expect(
      find.text(
        'Telegram may be blocked on this network. Turn on a VPN or add a proxy.',
      ),
      findsOneWidget,
    );
    expect(find.text('Proxy settings'), findsWidgets);
    expect(find.text('Use without Telegram'), findsOneWidget);
  });

  testWidgets('a connected Telegram shows no status and never the hint', (
    tester,
  ) async {
    await _pump(tester, TgConnection.ready);
    await tester.pump(const Duration(seconds: 30));

    expect(find.byKey(const ValueKey('connection-status')), findsNothing);
    expect(find.byKey(const ValueKey('connection-hint')), findsNothing);
  });

  testWidgets('the hint opens the proxy settings', (tester) async {
    await _pump(tester, TgConnection.connecting);
    await tester.pump(const Duration(seconds: 16));

    await tester.tap(find.widgetWithText(FilledButton, 'Proxy settings'));
    await tester.pumpAndSettle();

    expect(find.byType(ProxySettingsScreen), findsOneWidget);
  });

  test('TDLib connection states map to the status the screens show', () {
    expect(
      tgConnectionOf(const td.ConnectionStateWaitingForNetwork()),
      TgConnection.waitingForNetwork,
    );
    expect(
      tgConnectionOf(const td.ConnectionStateConnectingToProxy()),
      TgConnection.connectingToProxy,
    );
    expect(tgConnectionOf(const td.ConnectionStateReady()), TgConnection.ready);
  });
}
