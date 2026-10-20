import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/state/telegram_connection_providers.dart';
import 'package:tg_music/ui/screens/proxy_settings_screen.dart';

import '../support/fake_td.dart';

td.Proxy _proxy(int id, {required bool enabled, required td.ProxyType type}) =>
    td.Proxy(
      id: id,
      server: 'proxy$id.example.com',
      port: 1080,
      lastUsedDate: 0,
      isEnabled: enabled,
      type: type,
    );

Future<void> _pump(WidgetTester tester, FakeTd fake) async {
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tdSenderProvider.overrideWithValue(fake)],
      child: MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const ProxySettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _field(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

void main() {
  testWidgets('an empty list offers a direct connection and Add proxy', (
    tester,
  ) async {
    final fake = FakeTd();
    await _pump(tester, fake);

    expect(find.byKey(const ValueKey('proxy-none')), findsOneWidget);
    expect(find.byKey(const ValueKey('proxy-add')), findsOneWidget);
    expect(fake.callsOf<td.GetProxies>(), hasLength(1));
  });

  testWidgets('adding an MTProto proxy calls AddProxy with enable on', (
    tester,
  ) async {
    final fake = FakeTd();
    await _pump(tester, fake);

    await tester.tap(find.byKey(const ValueKey('proxy-add')));
    await tester.pumpAndSettle();
    await _field(tester, 'proxy-server', ' mt.example.com ');
    await _field(tester, 'proxy-port', '443');
    await _field(tester, 'proxy-secret', 'ee00112233445566778899aabbccddeeff');
    await tester.tap(find.byKey(const ValueKey('proxy-save')));
    await tester.pumpAndSettle();

    final adds = fake.callsOf<td.AddProxy>();
    expect(adds, hasLength(1));
    expect(adds.single.server, 'mt.example.com');
    expect(adds.single.port, 443);
    expect(adds.single.enable, isTrue);
    expect(adds.single.type, isA<td.ProxyTypeMtproto>());
    expect(
      (adds.single.type as td.ProxyTypeMtproto).secret,
      'ee00112233445566778899aabbccddeeff',
    );
    // Back on the list, with the new proxy in it.
    expect(find.byKey(const ValueKey('proxy-100')), findsOneWidget);
    expect(find.textContaining('mt.example.com:443'), findsOneWidget);
  });

  testWidgets('a SOCKS5 proxy keeps its user and password', (tester) async {
    final fake = FakeTd();
    await _pump(tester, fake);

    await tester.tap(find.byKey(const ValueKey('proxy-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MTProto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOCKS5').last);
    await tester.pumpAndSettle();
    await _field(tester, 'proxy-server', 'socks.example.com');
    await _field(tester, 'proxy-port', '1080');
    await _field(tester, 'proxy-user', 'alice');
    await _field(tester, 'proxy-pass', 'secret');
    await tester.tap(find.byKey(const ValueKey('proxy-save')));
    await tester.pumpAndSettle();

    final add = fake.callsOf<td.AddProxy>().single;
    expect(add.type, isA<td.ProxyTypeSocks5>());
    final type = add.type as td.ProxyTypeSocks5;
    expect(type.username, 'alice');
    expect(type.password, 'secret');
  });

  testWidgets('choosing a saved proxy calls EnableProxy; No proxy disables', (
    tester,
  ) async {
    final fake = FakeTd(
      proxies: [
        _proxy(
          1,
          enabled: true,
          type: td.ProxyTypeSocks5(username: '', password: ''),
        ),
        _proxy(
          2,
          enabled: false,
          type: td.ProxyTypeHttp(username: '', password: '', httpOnly: false),
        ),
      ],
    );
    await _pump(tester, fake);

    await tester.tap(find.byKey(const ValueKey('proxy-2')));
    await tester.pumpAndSettle();
    expect(fake.callsOf<td.EnableProxy>().map((c) => c.proxyId), [2]);

    await tester.tap(find.byKey(const ValueKey('proxy-none')));
    await tester.pumpAndSettle();
    expect(fake.callsOf<td.DisableProxy>(), hasLength(1));
  });

  testWidgets('Test shows the round trip in milliseconds', (tester) async {
    final fake = FakeTd(
      proxies: [
        _proxy(
          1,
          enabled: false,
          type: td.ProxyTypeSocks5(username: '', password: ''),
        ),
      ],
    );
    await _pump(tester, fake);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();

    expect(fake.callsOf<td.PingProxy>().single.proxyId, 1);
    expect(find.text('123 ms'), findsOneWidget);
  });

  testWidgets('Remove calls RemoveProxy and the list drops the row', (
    tester,
  ) async {
    final fake = FakeTd(
      proxies: [
        _proxy(
          1,
          enabled: false,
          type: td.ProxyTypeSocks5(username: '', password: ''),
        ),
      ],
    );
    await _pump(tester, fake);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    // Asks first.
    expect(find.text('Remove this proxy?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(fake.callsOf<td.RemoveProxy>().single.proxyId, 1);
    expect(find.byKey(const ValueKey('proxy-1')), findsNothing);
  });

  testWidgets('Cancel in the remove dialog keeps the proxy', (tester) async {
    final fake = FakeTd(
      proxies: [
        _proxy(
          1,
          enabled: false,
          type: td.ProxyTypeSocks5(username: '', password: ''),
        ),
      ],
    );
    await _pump(tester, fake);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(fake.callsOf<td.RemoveProxy>(), isEmpty);
    expect(find.byKey(const ValueKey('proxy-1')), findsOneWidget);
  });

  testWidgets('a pasted proxy link fills the editor', (tester) async {
    final fake = FakeTd();
    await _pump(tester, fake);

    await tester.tap(find.byKey(const ValueKey('proxy-add')));
    await tester.pumpAndSettle();
    await _field(
      tester,
      'proxy-link',
      'https://t.me/proxy?server=link.example.com&port=8443&secret=abcdef',
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('proxy-server')))
          .controller!
          .text,
      'link.example.com',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('proxy-port')))
          .controller!
          .text,
      '8443',
    );
  });
}
