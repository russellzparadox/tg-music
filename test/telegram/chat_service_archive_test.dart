import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:handy_tdlib/api.dart' as td;
import 'package:tg_music/telegram/chat_service.dart';
import 'package:tg_music/telegram/td_client.dart';

/// Answers LoadChats with 404 (all loaded) and records which lists were asked.
class _FakeTd extends Fake implements TdClient {
  final updatesCtl = StreamController<td.TdObject>.broadcast();
  final loaded = <Type>[];

  @override
  Stream<td.TdObject> get updates => updatesCtl.stream;

  @override
  Future<T> send<T extends td.TdObject>(
    td.TdFunction fn, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (fn is td.LoadChats) {
      loaded.add(fn.chatList.runtimeType);
      throw TdException(404, 'Not Found');
    }
    throw UnimplementedError('${fn.runtimeType}');
  }
}

void main() {
  test('loadChats loads the main list, then the archive', () async {
    final client = _FakeTd();
    final service = ChatService(client)..start();

    await service.loadChats();
    expect(client.loaded, [td.ChatListMain, td.ChatListArchive]);
  });
}
