/// Static index of every Settings row, for the search field on the Settings
/// screen. Pure data: no widgets here, so the list can be tested on its own.
///
/// Each entry names the row it sits under ([SettingsEntry.anchor]), the group
/// it belongs to, and, for rows inside a sub-page, the [SettingsPage] to open.
/// The anchor is the id of a row rendered on the Settings screen itself; an
/// entry whose anchor is not on screen (for example a Telegram row while
/// Telegram is off) is left out of the results.
library;

/// Sub-pages reachable from Settings. The switch that builds each one lives
/// in settings_search.dart.
enum SettingsPage {
  equalizer,
  storage,
  chatPicker,
  syncedChats,
  proxy,
  telegramConnect,
  device,
  youtube,
  history,
  stats,
  lyricsSources,
  recycleBin,
  backup,
  diagnostics,
  support,
}

class SettingsEntry {
  const SettingsEntry({
    required this.id,
    required this.title,
    required this.section,
    required this.anchor,
    this.subtitle,
    this.keywords = const [],
    this.page,
  });

  /// Unique across the index.
  final String id;
  final String title;

  /// Shown under the title in results, after the section.
  final String? subtitle;

  /// Group header on the Settings screen, such as "Audio".
  final String section;

  /// Synonyms and related words, Persian ones included where obvious.
  final List<String> keywords;

  /// Id of the row on the Settings screen this entry sits under, or the row
  /// that opens [page]. Also the row that is scrolled to and highlighted.
  final String anchor;

  /// Sub-page the entry lives on. Null means the anchor row itself.
  final SettingsPage? page;
}

/// Every settings entry, in the order of the Settings screen.
const List<SettingsEntry> kSettingsIndex = [
  // Sources
  SettingsEntry(
    id: 'device',
    title: 'On this device',
    section: 'Sources',
    anchor: 'device',
    page: SettingsPage.device,
    keywords: ['local', 'phone', 'files', 'folders', 'محلی', 'گوشی', 'دستگاه'],
  ),
  SettingsEntry(
    id: 'device.rescan',
    title: 'Rescan',
    section: 'Sources',
    anchor: 'device',
    page: SettingsPage.device,
    keywords: ['scan', 'refresh', 'اسکن'],
  ),
  SettingsEntry(
    id: 'device.folders',
    title: 'Folders',
    section: 'Sources',
    anchor: 'device',
    page: SettingsPage.device,
    keywords: ['folder', 'pick folder', 'پوشه'],
  ),
  SettingsEntry(
    id: 'telegram_pick_chats',
    title: 'Pick chats',
    subtitle: 'Choose which Telegram chats to import from',
    section: 'Sources',
    anchor: 'telegram_pick_chats',
    page: SettingsPage.chatPicker,
    keywords: ['telegram', 'chat', 'channel', 'import', 'گروه', 'چت', 'تلگرام'],
  ),
  SettingsEntry(
    id: 'telegram_pick_chats.add',
    title: 'Add a chat',
    subtitle: 'By @username or t.me link',
    section: 'Sources',
    anchor: 'telegram_pick_chats',
    page: SettingsPage.chatPicker,
    keywords: ['username', 'link', 'افزودن', 'تلگرام'],
  ),
  SettingsEntry(
    id: 'telegram_synced_chats',
    title: 'Synced chats',
    subtitle: 'Track counts and sync for the chats you picked',
    section: 'Sources',
    anchor: 'telegram_synced_chats',
    page: SettingsPage.syncedChats,
    keywords: ['sync', 'track count', 'همگام', 'تلگرام'],
  ),
  SettingsEntry(
    id: 'telegram_proxy',
    title: 'Proxy',
    subtitle: 'Use a proxy if Telegram is blocked here',
    section: 'Sources',
    anchor: 'telegram_proxy',
    page: SettingsPage.proxy,
    keywords: ['socks', 'mtproto', 'vpn', 'blocked', 'پروکسی', 'فیلتر'],
  ),
  SettingsEntry(
    id: 'telegram_proxy.add',
    title: 'Add proxy',
    section: 'Sources',
    anchor: 'telegram_proxy',
    page: SettingsPage.proxy,
    keywords: ['new proxy', 'server', 'port', 'پروکسی'],
  ),
  SettingsEntry(
    id: 'telegram_signout',
    title: 'Sign out',
    subtitle: 'Telegram is connected',
    section: 'Sources',
    anchor: 'telegram_signout',
    keywords: ['log out', 'logout', 'account', 'remove library', 'خروج'],
  ),
  SettingsEntry(
    id: 'telegram_off',
    title: 'Turn off Telegram',
    section: 'Sources',
    anchor: 'telegram_off',
    keywords: ['disable', 'hide', 'خاموش', 'تلگرام'],
  ),
  SettingsEntry(
    id: 'telegram_connect',
    title: 'Telegram',
    subtitle: 'Off. Connect to play songs from your chats',
    section: 'Sources',
    anchor: 'telegram_connect',
    page: SettingsPage.telegramConnect,
    keywords: [
      'connect',
      'login',
      'log in',
      'sign in',
      'ورود',
      'اتصال',
      'تلگرام',
    ],
  ),
  SettingsEntry(
    id: 'youtube',
    title: 'YouTube Music',
    section: 'Sources',
    anchor: 'youtube',
    page: SettingsPage.youtube,
    keywords: ['youtube', 'yt', 'streaming', 'یوتیوب'],
  ),
  SettingsEntry(
    id: 'youtube.autoplay',
    title: 'Autoplay similar songs',
    section: 'Sources',
    anchor: 'youtube',
    page: SettingsPage.youtube,
    keywords: ['radio', 'similar', 'پخش خودکار'],
  ),
  SettingsEntry(
    id: 'youtube.sync_likes',
    title: 'Sync likes with YouTube Music',
    section: 'Sources',
    anchor: 'youtube',
    page: SettingsPage.youtube,
    keywords: ['like', 'favorite', 'لایک', 'یوتیوب'],
  ),
  SettingsEntry(
    id: 'youtube.clear_streams',
    title: 'Clear saved YouTube streams',
    section: 'Sources',
    anchor: 'youtube',
    page: SettingsPage.youtube,
    keywords: ['cache', 'stream', 'کش'],
  ),

  // Appearance
  SettingsEntry(
    id: 'style',
    title: 'Style',
    section: 'Appearance',
    anchor: 'style',
    keywords: [
      'apple music',
      'material',
      'one ui',
      'design',
      'look',
      'سبک',
      'ظاهر',
    ],
  ),
  SettingsEntry(
    id: 'accent',
    title: 'Accent colour',
    section: 'Appearance',
    anchor: 'accent',
    keywords: ['color', 'wallpaper', 'material you', 'رنگ', 'تم'],
  ),
  SettingsEntry(
    id: 'theme',
    title: 'Theme',
    section: 'Appearance',
    anchor: 'theme',
    keywords: ['dark', 'light', 'system', 'dark mode', 'night', 'تیره', 'روشن'],
  ),
  SettingsEntry(
    id: 'effects',
    title: 'Effects',
    section: 'Appearance',
    anchor: 'effects',
    keywords: [
      'blur',
      'glow',
      'animation',
      'battery',
      'power',
      'افکت',
      'باتری',
    ],
  ),
  SettingsEntry(
    id: 'beat',
    title: 'Beat animation',
    section: 'Appearance',
    anchor: 'beat',
    keywords: ['pulse', 'beat', 'move', 'ضرب', 'حرکت'],
  ),
  SettingsEntry(
    id: 'cover_shape',
    title: 'Cover shape',
    section: 'Appearance',
    anchor: 'cover_shape',
    keywords: ['shape', 'round', 'square', 'artwork', 'شکل', 'جلد'],
  ),
  SettingsEntry(
    id: 'player_background',
    title: 'Player background',
    section: 'Appearance',
    anchor: 'player_background',
    keywords: ['wallpaper', 'background', 'blur', 'پس‌زمینه'],
  ),
  SettingsEntry(
    id: 'black_theme',
    title: 'Pure black theme',
    section: 'Appearance',
    anchor: 'black_theme',
    keywords: ['oled', 'amoled', 'black', 'dark', 'سیاه'],
  ),

  // Audio
  SettingsEntry(
    id: 'equalizer',
    title: 'Equalizer',
    section: 'Audio',
    anchor: 'equalizer',
    page: SettingsPage.equalizer,
    keywords: ['eq', 'bass', 'treble', 'preset', 'اکولایزر', 'بم', 'زیر'],
  ),
  SettingsEntry(
    id: 'equalizer.loudness',
    title: 'Loudness boost',
    section: 'Audio',
    anchor: 'equalizer',
    page: SettingsPage.equalizer,
    keywords: ['volume', 'gain', 'loud', 'بلندی صدا', 'تقویت'],
  ),
  SettingsEntry(
    id: 'equalizer.system',
    title: 'System equalizer',
    section: 'Audio',
    anchor: 'equalizer',
    page: SettingsPage.equalizer,
    keywords: ['android', 'phone equalizer', 'اکولایزر سیستم'],
  ),
  SettingsEntry(
    id: 'stereo_swipe',
    title: 'Stereo swipe effect',
    subtitle: 'Pan the audio left or right as you swipe a song',
    section: 'Audio',
    anchor: 'stereo_swipe',
    keywords: ['pan', 'balance', 'left', 'right', 'stereo', 'استریو'],
  ),
  SettingsEntry(
    id: 'preview_swipe',
    title: 'Preview songs while swiping',
    subtitle: 'Hear the next or previous song fade in as you drag',
    section: 'Audio',
    anchor: 'preview_swipe',
    keywords: ['preview', 'fade', 'swipe', 'پیش‌نمایش'],
  ),
  SettingsEntry(
    id: 'transitions',
    title: 'Song transitions',
    section: 'Audio',
    anchor: 'transitions',
    keywords: [
      'fade',
      'crossfade',
      'mix',
      'automix',
      'dj',
      'smooth',
      'انتقال',
      'فید',
    ],
  ),
  SettingsEntry(
    id: 'download_ahead',
    title: 'Download ahead',
    section: 'Audio',
    anchor: 'download_ahead',
    keywords: ['preload', 'next songs', 'buffer', 'prefetch', 'دانلود'],
  ),

  // Storage
  SettingsEntry(
    id: 'storage',
    title: 'Storage',
    section: 'Storage',
    anchor: 'storage',
    page: SettingsPage.storage,
    keywords: [
      'cache',
      'space',
      'disk',
      'memory',
      'clear',
      'فضا',
      'حافظه',
      'کش',
    ],
  ),
  SettingsEntry(
    id: 'storage.cache_limit',
    title: 'Cache limit',
    section: 'Storage',
    anchor: 'storage',
    page: SettingsPage.storage,
    keywords: ['limit', 'size', 'محدودیت'],
  ),
  SettingsEntry(
    id: 'storage.keep_favorites',
    title: 'Keep favorites',
    section: 'Storage',
    anchor: 'storage',
    page: SettingsPage.storage,
    keywords: ['favourites', 'liked', 'keep', 'علاقه‌مندی'],
  ),
  SettingsEntry(
    id: 'storage.clear_all',
    title: 'Clear all downloads',
    section: 'Storage',
    anchor: 'storage',
    page: SettingsPage.storage,
    keywords: ['delete downloads', 'remove', 'پاک'],
  ),
  SettingsEntry(
    id: 'auto_covers',
    title: 'Auto-load covers',
    subtitle: "Fetch every song's cover from Telegram in the background",
    section: 'Storage',
    anchor: 'auto_covers',
    keywords: ['cover', 'artwork', 'image', 'album art', 'کاور', 'تصویر'],
  ),
  SettingsEntry(
    id: 'load_covers',
    title: 'Load all covers now',
    section: 'Storage',
    anchor: 'load_covers',
    keywords: ['cover', 'artwork', 'album art', 'کاور'],
  ),
  SettingsEntry(
    id: 'download_all',
    title: 'Download all',
    subtitle: 'Save every song to this device',
    section: 'Storage',
    anchor: 'download_all',
    keywords: ['offline', 'save', 'دانلود همه'],
  ),
  SettingsEntry(
    id: 'save_to_phone',
    title: 'Save downloaded songs to phone',
    subtitle: 'Copies files to Music/TG Music',
    section: 'Storage',
    anchor: 'save_to_phone',
    keywords: ['export', 'copy', 'music folder', 'ذخیره', 'گوشی'],
  ),

  // Listening
  SettingsEntry(
    id: 'stats',
    title: 'Listening stats',
    section: 'Listening',
    anchor: 'stats',
    page: SettingsPage.stats,
    keywords: ['statistics', 'top songs', 'top artists', 'آمار'],
  ),
  SettingsEntry(
    id: 'history',
    title: 'Play history',
    section: 'Listening',
    anchor: 'history',
    page: SettingsPage.history,
    keywords: ['recent', 'played', 'log', 'تاریخچه', 'پخش'],
  ),
  SettingsEntry(
    id: 'history.clear',
    title: 'Clear play history',
    section: 'Listening',
    anchor: 'history',
    page: SettingsPage.history,
    keywords: ['delete history', 'پاک کردن تاریخچه'],
  ),

  // Lyrics
  SettingsEntry(
    id: 'lyrics_sources',
    title: 'Lyrics sources',
    section: 'Lyrics',
    anchor: 'lyrics_sources',
    page: SettingsPage.lyricsSources,
    keywords: ['lyrics', 'providers', 'order', 'متن ترانه', 'منبع'],
  ),
  SettingsEntry(
    id: 'lyrics_sources.reset',
    title: 'Reset lyrics sources to default order',
    section: 'Lyrics',
    anchor: 'lyrics_sources',
    page: SettingsPage.lyricsSources,
    keywords: ['reset', 'default', 'بازنشانی'],
  ),
  SettingsEntry(
    id: 'prefer_synced',
    title: 'Prefer synced lyrics',
    subtitle: 'Keep looking in later sources when one only has plain text',
    section: 'Lyrics',
    anchor: 'prefer_synced',
    keywords: ['timed', 'karaoke', 'synced', 'همزمان', 'متن همگام'],
  ),

  // Last.fm (its rows share one group anchor)
  SettingsEntry(
    id: 'lastfm',
    title: 'Last.fm',
    section: 'Last.fm',
    anchor: 'lastfm',
    keywords: ['scrobble', 'scrobbling', 'lastfm', 'اسکروبل'],
  ),
  SettingsEntry(
    id: 'lastfm.scrobbling',
    title: 'Scrobbling',
    subtitle: 'Log songs after you have listened to them',
    section: 'Last.fm',
    anchor: 'lastfm',
    keywords: ['log', 'history', 'اسکروبل'],
  ),
  SettingsEntry(
    id: 'lastfm.now_playing',
    title: 'Now playing',
    subtitle: 'Show the song you are playing on your profile',
    section: 'Last.fm',
    anchor: 'lastfm',
    keywords: ['profile', 'status', 'در حال پخش'],
  ),
  SettingsEntry(
    id: 'lastfm.sync_loves',
    title: 'Sync loves',
    section: 'Last.fm',
    anchor: 'lastfm',
    keywords: ['like', 'favorite', 'love', 'لایک'],
  ),
  SettingsEntry(
    id: 'lastfm.api_key',
    title: 'Use your own API key',
    section: 'Last.fm',
    anchor: 'lastfm',
    keywords: ['api key', 'shared secret', 'کلید'],
  ),

  // Data
  SettingsEntry(
    id: 'recycle_bin',
    title: 'Recycle bin',
    subtitle: 'Songs you moved out of your library',
    section: 'Data',
    anchor: 'recycle_bin',
    page: SettingsPage.recycleBin,
    keywords: ['trash', 'deleted', 'bin', 'restore', 'سطل', 'زباله', 'حذف'],
  ),
  SettingsEntry(
    id: 'recycle_bin.empty',
    title: 'Empty recycle bin',
    section: 'Data',
    anchor: 'recycle_bin',
    page: SettingsPage.recycleBin,
    keywords: ['delete forever', 'پاک کردن'],
  ),
  SettingsEntry(
    id: 'fix_song_info',
    title: 'Fix song info automatically',
    subtitle: 'Looks songs up online and fills in missing details',
    section: 'Data',
    anchor: 'fix_song_info',
    keywords: [
      'metadata',
      'tags',
      'title',
      'artist',
      'album',
      'year',
      'فراداده',
      'برچسب',
    ],
  ),
  SettingsEntry(
    id: 'backup',
    title: 'Backup and restore',
    subtitle: 'Playlists, history and settings',
    section: 'Data',
    anchor: 'backup',
    page: SettingsPage.backup,
    keywords: ['export', 'import', 'save', 'restore', 'پشتیبان', 'بازیابی'],
  ),
  SettingsEntry(
    id: 'backup.save',
    title: 'Save a backup file',
    section: 'Data',
    anchor: 'backup',
    page: SettingsPage.backup,
    keywords: ['export', 'ذخیره', 'پشتیبان'],
  ),
  SettingsEntry(
    id: 'backup.restore',
    title: 'Restore from a backup file',
    section: 'Data',
    anchor: 'backup',
    page: SettingsPage.backup,
    keywords: ['import', 'بازیابی'],
  ),

  // About
  SettingsEntry(
    id: 'support',
    title: 'Remove ads',
    subtitle: 'Enter a supporter code to remove the cards in the player',
    section: 'About',
    anchor: 'support',
    page: SettingsPage.support,
    keywords: [
      'donate',
      'supporter',
      'ads',
      'code',
      'donation',
      'تبلیغات',
      'حمایت',
      'کد',
    ],
  ),
  SettingsEntry(
    id: 'diagnostics',
    title: 'Diagnostics',
    subtitle: 'Recent app events, to copy when reporting a problem',
    section: 'About',
    anchor: 'diagnostics',
    page: SettingsPage.diagnostics,
    keywords: [
      'logs',
      'debug',
      'report',
      'bug',
      'problem',
      'گزارش',
      'خطا',
      'لاگ',
    ],
  ),
  SettingsEntry(
    id: 'about',
    title: 'About',
    section: 'About',
    anchor: 'about',
    keywords: ['version', 'credits', 'درباره', 'نسخه'],
  ),
  SettingsEntry(
    id: 'about.licenses',
    title: 'Licenses',
    section: 'About',
    anchor: 'about',
    keywords: ['open source', 'license', 'مجوز'],
  ),

  // Danger zone
  SettingsEntry(
    id: 'allow_chat_delete',
    title: 'Allow deleting songs from Telegram chats',
    subtitle: 'Lets you delete the original message from the chat',
    section: 'Danger zone',
    anchor: 'allow_chat_delete',
    keywords: [
      'delete',
      'remove',
      'message',
      'cannot be undone',
      'حذف',
      'تلگرام',
    ],
  ),
];
