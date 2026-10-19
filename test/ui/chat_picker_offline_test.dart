import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/tg_chat.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/telegram/chat_service.dart';
import 'package:tg_music/ui/screens/chat_picker_screen.dart';

/// Every Telegram call fails: the chat list cannot load.
class _DownChats extends Fake implements ChatService {
  @override
  Future<void> loadChats({int limit = 100}) async {
    throw Exception('no network');
  }
}

void main() {
  testWidgets('chats saved on the phone show while Telegram is unreachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceChatsProvider.overrideWith(
            (ref) async => const [
              SourceChat(chatId: -100, title: 'Saved Music'),
            ],
          ),
          chatsProvider.overrideWith((ref) => Stream.error(Exception('down'))),
          chatServiceProvider.overrideWithValue(_DownChats()),
        ],
        child: const MaterialApp(home: ChatPickerScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Saved Music'), findsOneWidget);
    expect(find.text('Could not load your chats'), findsNothing);
    expect(find.text('Try again'), findsNothing);
  });
}
