import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/telegram/telegram_link_service.dart';

void main() {
  // TDLib message ids are server ids shifted left by 20 bits.
  const serverId = 4242;
  const tdlibMessageId = serverId << 20;

  group('buildOpenMessageFallback', () {
    test('private chat uses user_id', () {
      expect(
        buildOpenMessageFallback(chatId: 123456789, messageId: tdlibMessageId),
        'tg://openmessage?user_id=123456789&message_id=4242',
      );
    });

    test('supergroup strips the -100 prefix', () {
      expect(
        buildOpenMessageFallback(
          chatId: -1001234567890,
          messageId: tdlibMessageId,
        ),
        'tg://openmessage?chat_id=1234567890&message_id=4242',
      );
    });

    test('channel id at the prefix boundary is stripped', () {
      expect(
        buildOpenMessageFallback(
          chatId: -1000000000001,
          messageId: tdlibMessageId,
        ),
        'tg://openmessage?chat_id=1&message_id=4242',
      );
    });

    test('basic group keeps the absolute id', () {
      expect(
        buildOpenMessageFallback(chatId: -987654, messageId: tdlibMessageId),
        'tg://openmessage?chat_id=987654&message_id=4242',
      );
    });

    test('returns null for chat id 0', () {
      expect(
        buildOpenMessageFallback(chatId: 0, messageId: tdlibMessageId),
        isNull,
      );
    });

    test('returns null when the server message id is not positive', () {
      expect(buildOpenMessageFallback(chatId: 5, messageId: 0), isNull);
      expect(buildOpenMessageFallback(chatId: 5, messageId: 1000), isNull);
    });
  });
}
