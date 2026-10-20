import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/ui/screens/error_screen.dart';
import 'package:tg_music/ui/screens/missing_keys_screen.dart';

void main() {
  testWidgets('ErrorScreen shows Retry by default and a custom retry label', (
    tester,
  ) async {
    var retried = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ErrorScreen(
          title: 'Could not reach Telegram',
          message: 'Check your connection and try again.',
          onRetry: () => retried++,
        ),
      ),
    );
    expect(find.text('Could not reach Telegram'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: ErrorScreen(
          title: 'Telegram session closed',
          onRetry: () => retried++,
          retryLabel: 'Sign in again',
        ),
      ),
    );
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Sign in again'));
    expect(retried, 2);
  });

  testWidgets('ErrorScreen without onRetry has no button', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: ErrorScreen(title: 'Sign-in not possible')),
    );
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets(
    'a slow load says it is taking longer after 15 s and offers Retry',
    (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: SlowLoadingScreen(
            label: 'Loading your library…',
            onRetry: () => retried++,
          ),
        ),
      );
      expect(find.text('Loading your library…'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);

      await tester.pump(const Duration(seconds: 14));
      expect(find.text('Retry'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('This is taking longer than usual'), findsOneWidget);
      expect(find.text('Loading your library…'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('slow-loading-retry')));
      expect(retried, 1);
    },
  );

  testWidgets('a load that finishes before 15 s never shows the slow state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SlowLoadingScreen(label: 'Loading your chats…', onRetry: () {}),
      ),
    );
    // Leaving the screen cancels the timer: nothing is left pending.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 20));
    expect(tester.takeException(), isNull);
  });

  testWidgets('MissingKeysScreen gives users plain copy and a way out', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: MissingKeysScreen())),
    );
    expect(
      find.textContaining('This build has no Telegram connection set up.'),
      findsOneWidget,
    );
    expect(find.text('Use music on this phone'), findsOneWidget);
    // The last button sits at the end of a lazy list: scroll to it.
    await tester.scrollUntilVisible(
      find.text("I've added the keys"),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text("I've added the keys"), findsOneWidget);
  });
}
