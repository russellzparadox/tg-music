import '../../../data/recap_dao.dart';

/// The Home card for the recap shows in December and January only.
bool isRecapSeason(DateTime now) =>
    now.month == DateTime.december || now.month == DateTime.january;

/// The year the Home card offers: the current year in December, the year that
/// just ended in January.
int recapCardYear(DateTime now) =>
    now.month == DateTime.january ? now.year - 1 : now.year;

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// English month name; [month] is 1 for January.
String recapMonthName(int month) => _monthNames[month - 1];

/// "2026" or "Last 30 days".
String recapPeriodTitle(RecapPeriod period) =>
    period.isLast30Days ? 'Last 30 days' : '${period.year}';

/// "12 h 34 min", "34 min", "0 min".
String recapMinutesText(int minutes) {
  if (minutes <= 0) return '0 min';
  if (minutes < 60) return '$minutes min';
  return '${minutes ~/ 60} h ${minutes % 60} min';
}

String recapPlaysLabel(int plays) => plays == 1 ? '1 play' : '$plays plays';

String recapSongsLabel(int songs) => songs == 1 ? '1 song' : '$songs songs';

String recapDayLabel(int days) => days == 1 ? '1 day' : '$days days';

/// "12 March 2026", for the first-song page.
String recapDateText(DateTime d) =>
    '${d.day} ${recapMonthName(d.month)} ${d.year}';

/// File name of the share image for [period]; contains no path separators.
String recapFileName(RecapPeriod period) =>
    'recap_${period.isLast30Days ? 'last30days' : period.year}.png';

/// Caption sent with the share image. [url] is the app link.
String recapShareCaption(Recap recap, String url) {
  final title = recapPeriodTitle(recap.period);
  return 'My music recap: $title. '
      '${recapMinutesText(recap.listenedMinutes)} listened, '
      '${recapPlaysLabel(recap.plays)}.\n$url';
}

/// Pages of a recap, in story order. A page is left out when its data is
/// missing, so the story never shows an empty card.
enum RecapPage {
  intro,
  topSongs,
  topArtists,
  topAlbums,
  topGenres,
  topMonth,
  streak,
  firstSong,
  newArtists,
  summary,
}

/// The story pages to show for [recap]. Empty for a period without plays.
List<RecapPage> recapPages(Recap recap) {
  if (recap.isEmpty) return const [];
  return [
    RecapPage.intro,
    if (recap.topSongs.isNotEmpty) RecapPage.topSongs,
    if (recap.topArtists.isNotEmpty) RecapPage.topArtists,
    if (recap.topAlbums.isNotEmpty) RecapPage.topAlbums,
    if (recap.topGenres.isNotEmpty) RecapPage.topGenres,
    if (recap.topMonth != null) RecapPage.topMonth,
    if (recap.longestStreakDays > 0) RecapPage.streak,
    if (recap.firstPlay != null) RecapPage.firstSong,
    if (recap.newArtists > 0) RecapPage.newArtists,
    RecapPage.summary,
  ];
}

/// Up to four cover paths for the collage: top songs first, then top albums.
/// Missing covers stay null so the collage keeps its four slots.
List<String?> recapCollagePaths(Recap recap, {int slots = 4}) {
  final seen = <String>{};
  final out = <String?>[];
  void add(String? path) {
    if (out.length >= slots) return;
    if (path == null || path.isEmpty || !seen.add(path)) return;
    out.add(path);
  }

  for (final s in recap.topSongs) {
    add(s.track.coverPath);
  }
  for (final a in recap.topAlbums) {
    add(a.coverPath);
  }
  while (out.length < slots) {
    out.add(null);
  }
  return out;
}
