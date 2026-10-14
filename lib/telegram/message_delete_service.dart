import '../core/models/track.dart';

/// Outcome of deleting a track's message from its Telegram chat (package J).
enum DeleteResult { deleted, notAllowed, failed }

/// Deletes the Telegram message behind a track (package J fills this in).
/// Skeleton: nothing is deleted and the result is [DeleteResult.failed].
class MessageDeleteService {
  MessageDeleteService();

  Future<DeleteResult> deleteFromChat(Track t) async => DeleteResult.failed;
}
