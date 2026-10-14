import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';

/// Moves the tracks to the recycle bin (hidden from the library, restorable).
/// Stub: the recycle-bin package replaces the body.
Future<void> moveToRecycleBin(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {}

/// Deletes the tracks' messages from their Telegram chats, after confirmation.
/// Stub: the recycle-bin package replaces the body.
Future<void> deleteFromChatWithUi(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
) async {}

/// Asks the user to confirm turning on deletion from Telegram chats. Returns
/// true only when the user confirms. Stub: always false.
Future<bool> confirmEnableChatDelete(
  BuildContext context,
  WidgetRef ref,
) async {
  return false;
}
