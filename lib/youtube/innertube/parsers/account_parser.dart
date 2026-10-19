/// Parsers for the signed-in pages: the account menu, library playlists and
/// the song lists of liked music and history. Parsing never throws; a shape
/// that does not match gives null or an empty list.
library;

import '../../auth/yt_session.dart';
import '../../models.dart';
import 'item_parsers.dart';
import 'json_utils.dart';

/// The account shown in Settings, from `account/account_menu`. Null when the
/// answer has no account header (signed out, or a changed shape).
YtAccount? parseAccountMenu(Object? json) {
  final header = asMap(findKey(json, 'activeAccountHeaderRenderer'));
  if (header == null) {
    logParse('account menu', missingRoot: true);
    return null;
  }
  final name = textOf(header['accountName']);
  final handle = textOf(header['channelHandle']);
  final avatar = thumbnailOf(header['accountPhoto']);
  if (name == null && handle == null) {
    logParse('account menu', missingRoot: true);
    return null;
  }
  return YtAccount(name: name, handle: handle, avatarUrl: avatar);
}

/// The playlists of a library page (`FEmusic_liked_playlists`), as grid cards
/// or list rows. Items that are not playlists, such as "New playlist", are
/// dropped. Duplicates by id are dropped too.
List<YtPlaylist> parseLibraryPlaylists(Object? json) {
  final found = <YtPlaylist>[];
  final seen = <String>{};
  var skipped = 0;

  void add(YtItem? item) {
    if (item is YtPlaylist) {
      if (seen.add(item.playlistId)) found.add(item);
    } else {
      skipped++;
    }
  }

  for (final card in findAllObjects(json, 'musicTwoRowItemRenderer')) {
    add(parseTwoRowItem(card));
  }
  for (final row in findAllObjects(json, 'musicResponsiveListItemRenderer')) {
    add(parseResponsiveItem(row));
  }
  if (found.isEmpty && skipped == 0) {
    logParse('library playlists', missingRoot: true);
  } else {
    logParse('library playlists', skipped: skipped);
  }
  return List.unmodifiable(found);
}
