import 'package:flutter/material.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../screens/group_detail_screen.dart';

/// Whether [t] has a real artist to open ([Track.unknownArtist] has none).
bool hasKnownArtist(Track t) {
  final artist = t.artist.trim();
  return artist.isNotEmpty && artist != Track.unknownArtist;
}

/// Whether [t] has a real album to open. Same rule as the album part of
/// `trackSubtitle`: empty or unknown means no album.
bool hasKnownAlbum(Track t) {
  final album = t.album.trim();
  return album.isNotEmpty && album != Track.unknownAlbum;
}

/// Opens the artist page for [t]'s artist ("Go to artist", Now Playing).
/// Takes the navigator so callers can capture it before closing a sheet.
void openArtistOf(NavigatorState navigator, Track t) {
  navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => GroupDetailScreen(
        field: GroupField.artist,
        groupKey: t.artist,
        label: t.artist,
      ),
    ),
  );
}

/// Opens the album page for [t]'s album ("Go to album", Now Playing).
void openAlbumOf(NavigatorState navigator, Track t) {
  navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => GroupDetailScreen(
        field: GroupField.album,
        groupKey: t.album,
        label: t.album,
        subtitle: hasKnownArtist(t) ? t.artist : null,
      ),
    ),
  );
}
