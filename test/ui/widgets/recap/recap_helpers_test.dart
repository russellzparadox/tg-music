import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/plays_dao.dart';
import 'package:tg_music/data/recap_dao.dart';
import 'package:tg_music/ui/widgets/recap/recap_helpers.dart';
import 'package:tg_music/ui/widgets/recap/recap_pages.dart';

Track _track(int n, {String? cover}) => Track(
  id: Track.makeId(1, n),
  chatId: 1,
  messageId: n,
  fileId: n,
  remoteUniqueId: 'ru_$n',
  title: 'Song $n',
  artist: 'Artist $n',
  duration: const Duration(minutes: 3),
  fileSize: 1000,
  mimeType: 'audio/mpeg',
  fileName: 'song$n.mp3',
  coverPath: cover,
  dateAdded: DateTime.fromMillisecondsSinceEpoch(1000 * n),
);

Recap _recap({
  RecapPeriod period = const RecapPeriod.year(2025),
  int plays = 0,
  int listenedMs = 0,
  List<TopSong> songs = const [],
  List<RecapGroup> artists = const [],
  List<RecapGroup> albums = const [],
  List<RecapGroup> genres = const [],
  RecapMonth? month,
  HistoryEntry? first,
  int streak = 0,
  int newArtists = 0,
}) => Recap(
  period: period,
  plays: plays,
  listenedMs: listenedMs,
  distinctSongs: songs.length,
  activeDays: streak,
  longestStreakDays: streak,
  topSongs: songs,
  topArtists: artists,
  topAlbums: albums,
  topGenres: genres,
  topMonth: month,
  firstPlay: first,
  newArtists: newArtists,
);

void main() {
  group('season and card year', () {
    test('Home card is in December and January only', () {
      for (var m = 1; m <= 12; m++) {
        final visible = isRecapSeason(DateTime(2026, m, 15));
        expect(visible, m == 1 || m == 12, reason: 'month $m');
      }
    });

    test('December offers this year, January offers the year that ended', () {
      expect(recapCardYear(DateTime(2026, 12, 3)), 2026);
      expect(recapCardYear(DateTime(2027, 1, 2)), 2026);
    });
  });

  group('labels', () {
    test('period title', () {
      expect(recapPeriodTitle(const RecapPeriod.last30Days()), 'Last 30 days');
      expect(recapPeriodTitle(const RecapPeriod.year(2024)), '2024');
    });

    test('minutes text', () {
      expect(recapMinutesText(0), '0 min');
      expect(recapMinutesText(45), '45 min');
      expect(recapMinutesText(154), '2 h 34 min');
    });

    test('plural labels', () {
      expect(recapPlaysLabel(1), '1 play');
      expect(recapPlaysLabel(2), '2 plays');
      expect(recapSongsLabel(1), '1 song');
      expect(recapDayLabel(3), '3 days');
    });

    test('month names and dates', () {
      expect(recapMonthName(1), 'January');
      expect(recapMonthName(12), 'December');
      expect(recapDateText(DateTime(2026, 3, 12, 9)), '12 March 2026');
    });

    test('file name has no separators and differs per period', () {
      expect(recapFileName(const RecapPeriod.year(2026)), 'recap_2026.png');
      expect(
        recapFileName(const RecapPeriod.last30Days()),
        'recap_last30days.png',
      );
    });

    test('share caption carries the minutes, plays and app link', () {
      final r = _recap(
        period: const RecapPeriod.year(2025),
        plays: 340,
        listenedMs: 2 * 3600000 + 34 * 60000,
      );
      final caption = recapShareCaption(r, 'https://example.test/app');
      expect(caption, contains('2025'));
      expect(caption, contains('2 h 34 min'));
      expect(caption, contains('340 plays'));
      expect(caption, endsWith('https://example.test/app'));
    });
  });

  group('recapPages', () {
    test('a period without plays has no story pages', () {
      expect(recapPages(_recap()), isEmpty);
    });

    test('a full recap shows every page in story order', () {
      final r = _recap(
        plays: 10,
        listenedMs: 600000,
        songs: [TopSong(_track(1), 3, 1000)],
        artists: [const RecapGroup('A', 3, 1000, null)],
        albums: [const RecapGroup('B', 3, 1000, null)],
        genres: [const RecapGroup('G', 3, 1000, null)],
        month: const RecapMonth(4, 10, 600000),
        first: HistoryEntry(1, _track(1), DateTime(2025, 1, 1, 8), 60000, true),
        streak: 5,
        newArtists: 2,
      );
      expect(recapPages(r), [
        RecapPage.intro,
        RecapPage.topSongs,
        RecapPage.topArtists,
        RecapPage.topAlbums,
        RecapPage.topGenres,
        RecapPage.topMonth,
        RecapPage.streak,
        RecapPage.firstSong,
        RecapPage.newArtists,
        RecapPage.summary,
      ]);
    });

    test('pages without data are left out', () {
      final r = _recap(
        plays: 2,
        listenedMs: 60000,
        songs: [TopSong(_track(1), 2, 60000)],
        streak: 1,
      );
      expect(recapPages(r), [
        RecapPage.intro,
        RecapPage.topSongs,
        RecapPage.streak,
        RecapPage.summary,
      ]);
    });
  });

  group('recapCollagePaths', () {
    test('takes distinct song covers first, then album covers, four slots', () {
      final r = _recap(
        plays: 5,
        songs: [
          TopSong(_track(1, cover: '/c/1.jpg'), 2, 1),
          TopSong(_track(2), 2, 1),
          TopSong(_track(3, cover: '/c/1.jpg'), 1, 1),
        ],
        albums: [const RecapGroup('Alb', 1, 1, '/c/alb.jpg')],
      );
      expect(recapCollagePaths(r), ['/c/1.jpg', '/c/alb.jpg', null, null]);
    });

    test('an empty recap gives four empty slots', () {
      expect(recapCollagePaths(_recap()), [null, null, null, null]);
    });
  });

  test('tones cycle through four container pairs', () {
    const scheme = ColorScheme.light();
    expect(recapToneFor(scheme, 0).background, scheme.primaryContainer);
    expect(recapToneFor(scheme, 4).background, scheme.primaryContainer);
    expect(recapToneFor(scheme, 1).foreground, scheme.onTertiaryContainer);
  });
}
