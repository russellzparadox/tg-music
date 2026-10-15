/// A Telegram chat the user can pull audio from.
class TgChat {
  final int id;
  final String title;
  final TgChatKind kind;
  final String? photoPath; // small local photo, once downloaded
  final int? photoFileId;

  /// In the user's Telegram archive rather than the main chat list.
  final bool archived;

  const TgChat({
    required this.id,
    required this.title,
    required this.kind,
    this.photoPath,
    this.photoFileId,
    this.archived = false,
  });
}

enum TgChatKind { private, group, supergroup, channel, secret }

/// A chat the user picked as a music source, plus sync bookkeeping.
class SourceChat {
  final int chatId;
  final String title;
  final DateTime? lastSynced;
  final int trackCount;

  const SourceChat({
    required this.chatId,
    required this.title,
    this.lastSynced,
    this.trackCount = 0,
  });
}
