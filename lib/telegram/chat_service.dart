import 'dart:async';

import '../core/text.dart';
import 'package:handy_tdlib/api.dart' as td;

import '../core/models/tg_chat.dart';
import 'td_client.dart';

/// Lists the user's Telegram chats for the source picker.
///
/// Uses LoadChats(chatListMain), then LoadChats(chatListArchive), in pages
/// until TDLib returns 404, keeping a
/// cache filled from updateNewChat / updateChatTitle / updateChatPhoto, and
/// downloads small chat photos lazily (DownloadFile priority 1).
class ChatService {
  ChatService(this.client);
  final TdClient client;

  final _chats = <int, TgChat>{}; // every chat seen via updates
  final _orders = <int, int>{}; // chat id -> position order in the main list
  final _archiveOrders = <int, int>{}; // chat id -> order in the archive
  final _photoOwners = <int, int>{}; // small photo file id -> chat id
  final _replay = _Replay<List<TgChat>>(const []);
  StreamSubscription<td.TdObject>? _sub;
  Future<void>? _loading;

  /// Starts listening to chat updates. Call once after login (AuthReady).
  void start() {
    if (_sub != null) return;
    _sub = client.updates.listen(_onUpdate);
  }

  /// All known chats ordered as in the Telegram main list (by position order),
  /// followed by archived chats (marked [TgChat.archived]).
  /// Emits again as more chats load or photos arrive.
  Stream<List<TgChat>> get chats => _replay.stream;

  /// Loads (more of) the main chat list. Safe to call repeatedly.
  Future<void> loadChats({int limit = 100}) =>
      _loading ??= _loadPages(limit).whenComplete(() => _loading = null);

  /// Resolves a public @username or t.me link to a chat (SearchPublicChat).
  Future<TgChat?> findPublicChat(String usernameOrLink) async {
    final username = _usernameFrom(usernameOrLink);
    if (username.isEmpty) return null;
    try {
      final chat = await client.send<td.Chat>(
        td.SearchPublicChat(username: username),
      );
      return _chats[chat.id] ?? _chatFrom(chat);
    } on TdException catch (e) {
      // 400 is what TDLib answers for an unknown or invalid username.
      if (e.code == 400) return null;
      rethrow;
    }
  }

  Future<void> _loadPages(int limit) async {
    await _loadList(const td.ChatListMain(), limit);
    await _loadList(const td.ChatListArchive(), limit);
  }

  Future<void> _loadList(td.ChatList list, int limit) async {
    while (true) {
      try {
        await client.send<td.Ok>(td.LoadChats(chatList: list, limit: limit));
      } on TdException catch (e) {
        if (e.code == 404) return; // all chats of this list are loaded
        rethrow;
      }
    }
  }

  void _onUpdate(td.TdObject update) {
    switch (update) {
      case td.UpdateNewChat(:final chat):
        _chats[chat.id] = _chatFrom(chat);
        for (final position in chat.positions) {
          _applyPosition(chat.id, position);
        }
        _requestPhoto(chat.id, chat.photo?.small);
        _emit();
      case td.UpdateChatTitle(:final chatId, :final title):
        final c = _chats[chatId];
        if (c == null) return;
        _chats[chatId] = TgChat(
          id: c.id,
          title: sanitizeUtf16(title),
          kind: c.kind,
          photoPath: c.photoPath,
          photoFileId: c.photoFileId,
        );
        _emit();
      case td.UpdateChatPhoto(:final chatId, :final photo):
        final c = _chats[chatId];
        if (c == null) return;
        _chats[chatId] = TgChat(
          id: c.id,
          title: c.title,
          kind: c.kind,
          photoPath: _localPhoto(photo?.small),
          photoFileId: photo?.small.id,
        );
        _requestPhoto(chatId, photo?.small);
        _emit();
      case td.UpdateChatPosition(:final chatId, :final position):
        _applyPosition(chatId, position);
        _emit();
      case td.UpdateFile(:final file):
        _onFile(file);
      default:
        break;
    }
  }

  void _applyPosition(int chatId, td.ChatPosition position) {
    final orders = switch (position.list) {
      td.ChatListMain() => _orders,
      td.ChatListArchive() => _archiveOrders,
      _ => null,
    };
    if (orders == null) return;
    if (position.order == 0) {
      orders.remove(chatId);
    } else {
      orders[chatId] = position.order;
    }
  }

  void _emit() {
    List<int> sorted(Map<int, int> orders, {Set<int> skip = const {}}) =>
        orders.keys
            .where((id) => _chats.containsKey(id) && !skip.contains(id))
            .toList()
          ..sort((a, b) {
            final byOrder = orders[b]!.compareTo(orders[a]!);
            return byOrder != 0 ? byOrder : b.compareTo(a);
          });
    final main = sorted(_orders);
    final archived = sorted(_archiveOrders, skip: main.toSet());
    _replay.add([
      for (final id in main) _chats[id]!,
      for (final id in archived) _asArchived(_chats[id]!),
    ]);
  }

  static TgChat _asArchived(TgChat c) => TgChat(
    id: c.id,
    title: c.title,
    kind: c.kind,
    photoPath: c.photoPath,
    photoFileId: c.photoFileId,
    archived: true,
  );

  void _requestPhoto(int chatId, td.File? small) {
    if (small == null || _localPhoto(small) != null) return;
    _photoOwners[small.id] = chatId;
    client
        .send<td.File>(
          td.DownloadFile(
            fileId: small.id,
            priority: 1,
            offset: 0,
            limit: 0,
            synchronous: false,
          ),
        )
        .then(_onFile)
        .catchError((Object _) {});
  }

  void _onFile(td.File file) {
    final chatId = _photoOwners[file.id];
    if (chatId == null) return;
    final path = _localPhoto(file);
    if (path == null) return;
    _photoOwners.remove(file.id);
    final c = _chats[chatId];
    if (c == null) return;
    _chats[chatId] = TgChat(
      id: c.id,
      title: c.title,
      kind: c.kind,
      photoPath: path,
      photoFileId: file.id,
    );
    _emit();
  }

  static String? _localPhoto(td.File? file) {
    if (file == null || !file.local.isDownloadingCompleted) return null;
    final path = file.local.path;
    return path.isNotEmpty ? path : null;
  }

  static TgChat _chatFrom(td.Chat chat) {
    final small = chat.photo?.small;
    return TgChat(
      id: chat.id,
      title: sanitizeUtf16(chat.title),
      kind: _kindOf(chat.type),
      photoPath: _localPhoto(small),
      photoFileId: small?.id,
    );
  }

  static TgChatKind _kindOf(td.ChatType type) => switch (type) {
    td.ChatTypePrivate() => TgChatKind.private,
    td.ChatTypeBasicGroup() => TgChatKind.group,
    td.ChatTypeSupergroup(:final isChannel) =>
      isChannel ? TgChatKind.channel : TgChatKind.supergroup,
    td.ChatTypeSecret() => TgChatKind.secret,
  };

  /// Accepts "@name", "name", "t.me/name" or "https://t.me/name/123".
  static String _usernameFrom(String input) {
    var s = input.trim();
    s = s.replaceFirst(
      RegExp(r'^(https?://)?(www\.)?(t\.me|telegram\.me|telegram\.dog)/'),
      '',
    );
    s = s.split(RegExp(r'[/?#]')).first;
    if (s.startsWith('@')) s = s.substring(1);
    return s;
  }
}

/// Holds the latest value and replays it to every new listener.
class _Replay<T> {
  _Replay(this._value);

  T _value;
  final _controller = StreamController<T>.broadcast();

  T get value => _value;

  void add(T v) {
    _value = v;
    _controller.add(v);
  }

  Stream<T> get stream {
    late final StreamController<T> out;
    StreamSubscription<T>? sub;
    out = StreamController<T>(
      onListen: () {
        out.add(_value);
        sub = _controller.stream.listen(out.add, onError: out.addError);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }
}
