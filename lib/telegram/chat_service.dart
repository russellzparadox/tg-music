import '../core/models/tg_chat.dart';
import 'td_client.dart';

/// Lists the user's Telegram chats for the source picker.
///
/// Uses LoadChats(chatListMain) in pages until TDLib returns 404, keeping a
/// cache filled from updateNewChat / updateChatTitle / updateChatPhoto, and
/// downloads small chat photos lazily (DownloadFile priority 1).
class ChatService {
  ChatService(this.client);
  final TdClient client;

  /// Starts listening to chat updates. Call once after login (AuthReady).
  void start() => throw UnimplementedError();

  /// All known chats ordered as in the Telegram main list (by position order).
  /// Emits again as more chats load or photos arrive.
  Stream<List<TgChat>> get chats => throw UnimplementedError();

  /// Loads (more of) the main chat list. Safe to call repeatedly.
  Future<void> loadChats({int limit = 100}) => throw UnimplementedError();

  /// Resolves a public @username or t.me link to a chat (SearchPublicChat).
  Future<TgChat?> findPublicChat(String usernameOrLink) =>
      throw UnimplementedError();
}
