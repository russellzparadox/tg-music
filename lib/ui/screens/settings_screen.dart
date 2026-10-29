import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/cover_loader_providers.dart';
import '../../state/cover_prefs.dart';
import '../../state/download_ahead_provider.dart';
import '../../state/cover_shape_provider.dart';
import '../../state/effects_providers.dart';
import '../../state/fade_providers.dart';
import '../../state/lyrics_providers.dart';
import '../../state/providers.dart';
import '../../state/sources_providers.dart';
import '../../state/device_music_providers.dart';
import '../../state/youtube_providers.dart';
import '../../state/storage_providers.dart';
import '../../state/preview_swipe_provider.dart';
import '../../state/stereo_swipe_provider.dart';
import '../../state/appearance_providers.dart';
import '../../state/recycle_bin_providers.dart';
import '../../lyrics/lyrics_provider.dart';
import '../../metadata/fix_song_info.dart';
import '../../scrobble/lastfm_client.dart';
import '../../scrobble/lastfm_providers.dart';
import '../../ads/sponsored.dart' show kAppVersion;
import '../../telegram/cover_bulk_loader.dart';
import '../util/errors.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import '../util/format.dart';
import '../widgets/appearance_dialogs.dart';
import '../widgets/apple_list.dart';
import '../widgets/export_actions.dart';
import '../widgets/recycle_bin_actions.dart';
import '../widgets/transitions_sheet.dart';
import 'backup_screen.dart';
import 'chat_picker_screen.dart';
import 'chats_screen.dart';
import 'source_pages.dart';
import 'proxy_settings_screen.dart';
import 'diagnostics_screen.dart';
import '../../support/support_providers.dart';
import '../../support/support_screen.dart';
import 'equalizer_screen.dart';
import 'history_screen.dart';
import 'lyrics_sources_screen.dart';
import 'recycle_bin_screen.dart';
import 'stats_screen.dart';
import 'storage_screen.dart';
import '../widgets/oneui_dialog.dart';
import '../widgets/player/beat_animation_setting.dart';
import '../settings/settings_index.dart';
import '../settings/settings_search.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busy = false;

  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  final _highlight = ValueNotifier<String?>(null);
  final _anchorKeys = <String, GlobalKey>{};

  /// Ids of the rows built by the last build, in screen order.
  final _rendered = <String>[];
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    _searchCtrl.dispose();
    _highlight.dispose();
    super.dispose();
  }

  /// Wraps one row so a search result can scroll to it and flash it.
  Widget _anchor(String id, Widget child) {
    _rendered.add(id);
    return SettingsAnchor(
      key: _anchorKeys.putIfAbsent(id, () => GlobalKey()),
      id: id,
      highlight: _highlight,
      child: child,
    );
  }

  /// Opens a search result: its sub-page, or the row scrolled to and flashed.
  void _openEntry(SettingsEntry entry) {
    _searchCtrl.clear();
    setState(() => _query = '');
    final page = entry.page;
    if (page != null) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => settingsPageScreen(page)));
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _revealAnchor(entry.anchor),
    );
  }

  /// Scrolls the row [id] into view and flashes it. Rows off screen are not
  /// built yet, so the list is first moved roughly towards them.
  void _revealAnchor(String id, [int attempt = 0]) {
    if (!mounted) return;
    final target = _anchorKeys[id]?.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0.3,
      ).whenComplete(() {
        if (!mounted) return;
        _highlight.value = null;
        _highlight.value = id;
      });
      return;
    }
    if (attempt >= 8 || !_scroll.hasClients) return;
    final index = _rendered.indexOf(id);
    if (index >= 0 && _rendered.isNotEmpty) {
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo((max * index / _rendered.length).clamp(0.0, max));
    }
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _revealAnchor(id, attempt + 1),
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Starts a bulk cover load, or cancels the one running.
  Future<void> _toggleCoverLoad() async {
    final loader = ref.read(coverBulkLoaderProvider);
    if (loader.current.running) {
      loader.cancel();
      return;
    }
    await loader.loadAll(retryFailed: true);
    if (!mounted || loader.wasCancelled) return;
    _snack(
      loader.current.total == 0 ? 'No songs need a cover' : 'Covers loaded',
    );
  }

  Future<void> _downloadAll() async {
    setState(() => _busy = true);
    try {
      final all = await ref
          .read(repositoryProvider)
          .tracks(const LibraryQuery());
      final pending = all.where((t) => !t.isDownloaded).toList();
      if (!mounted) return;
      if (pending.isEmpty) {
        _snack('Everything is already downloaded');
        return;
      }
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Download all songs?'),
          content: Text(
            '${songCountLabel(pending.length)} will be downloaded in the background. '
            'This can use a lot of storage and data.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      // Fire and forget: progress shows through the download providers.
      ref.read(downloadServiceProvider).downloadAll(pending).catchError((
        Object e,
      ) {
        _snack(friendlyError(e));
      });
      _snack('Downloading ${songCountLabel(pending.length)} in the background');
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logOut() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out of Telegram?'),
        content: const Text(
          'This signs you out of Telegram and removes your library from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final player = ref.read(playerServiceProvider);
    final repo = ref.read(repositoryProvider);
    // Pop every pushed screen so the root gate's login flow is visible; this
    // disposes this screen, so the messenger is captured first.
    final messenger = ScaffoldMessenger.maybeOf(context);
    final auth = ref.read(authServiceProvider);
    Navigator.of(context).popUntil((r) => r.isFirst);
    // Stop playback: the queue points at files of the old account.
    await player.playQueue(const []);
    try {
      await repo.clearAll();
      await auth.logOut();
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final eq = ref.watch(eqSettingsProvider).value;
    final fade = ref.watch(fadeLengthProvider).value ?? FadePrefs.current;
    final ahead =
        ref.watch(downloadAheadProvider).value ?? DownloadAheadPrefs.current;
    final cache = ref.watch(cacheStatsProvider);
    final autoCovers =
        ref.watch(coverAutoLoadProvider).value ?? CoverAutoLoadPrefs.current;
    final telegramOn = ref.watch(telegramOnProvider);
    // The bulk cover load fetches from Telegram: not watched while it is off.
    final coverLoad = telegramOn
        ? ref.watch(coverLoadProgressProvider).value ??
              const CoverLoadProgress()
        : const CoverLoadProgress();
    final missingCovers = ref.watch(coversMissingProvider).value ?? 0;
    final apple = context.isApple;
    // Navigation rows end in a chevron in the Apple style.
    final Widget? chev = apple ? const AppleChevron() : null;
    _rendered.clear();
    final appearance = <Widget>[
      _anchor('style', const _StyleChoice()),
      _anchor('accent', const _AccentChoice()),
      _anchor('theme', const _ThemeChoice()),
      _anchor('effects', const _EffectsChoice()),
      _anchor('beat', const BeatAnimationTile()),
      _anchor('cover_shape', const CoverShapePicker()),
    ];
    final audio = <Widget>[
      _anchor(
        'equalizer',
        ListTile(
          leading: _lead(Icons.equalizer_rounded),
          title: const Text('Equalizer'),
          trailing: chev,
          subtitle: Text(
            eq == null
                ? 'Loading…'
                : (eq.enabled ? _presetLabel(eq.preset) : 'Off'),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const EqualizerScreen()),
          ),
        ),
      ),
      _anchor(
        'stereo_swipe',
        SwitchListTile(
          secondary: _lead(Icons.surround_sound_rounded),
          title: const Text('Stereo swipe effect'),
          subtitle: const Text(
            'Pan the audio left or right as you swipe a song',
          ),
          value: ref.watch(stereoSwipeProvider),
          onChanged: (v) => ref.read(stereoSwipeProvider.notifier).set(v),
        ),
      ),
      _anchor(
        'preview_swipe',
        SwitchListTile(
          secondary: _lead(Icons.hearing_rounded),
          title: const Text('Preview songs while swiping'),
          subtitle: const Text(
            'Hear the next or previous song fade in as you drag',
          ),
          value: ref.watch(previewSwipeProvider),
          onChanged: (v) => ref.read(previewSwipeProvider.notifier).set(v),
        ),
      ),
      _anchor(
        'transitions',
        ListTile(
          leading: _lead(Icons.blur_linear_rounded),
          title: const Text('Song transitions'),
          trailing: chev,
          subtitle: Text(_fadeLabel(fade)),
          onTap: () => _pickFade(fade),
        ),
      ),
      _anchor(
        'download_ahead',
        ListTile(
          leading: _lead(Icons.download_for_offline_outlined),
          title: const Text('Download ahead'),
          trailing: chev,
          subtitle: Text(_aheadLabel(ahead)),
          onTap: () => _pickAhead(ahead),
        ),
      ),
    ];
    final storage = <Widget>[
      _anchor(
        'storage',
        ListTile(
          leading: _lead(Icons.storage_rounded),
          title: const Text('Storage'),
          trailing: chev,
          subtitle: Text(
            cache.when(
              skipLoadingOnReload: true,
              data: (s) => '${_bytesLabel(s.totalBytes)} used',
              loading: () => 'Calculating...',
              error: (e, _) => 'Could not measure',
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const StorageScreen()),
          ),
        ),
      ),
      if (telegramOn)
        _anchor(
          'auto_covers',
          SwitchListTile(
            secondary: _lead(Icons.image_outlined),
            title: const Text('Auto-load covers'),
            subtitle: const Text(
              "Fetch every song's cover from Telegram in the background",
            ),
            value: autoCovers,
            onChanged: (v) => CoverAutoLoadPrefs.set(v),
          ),
        ),
      if (telegramOn)
        _anchor(
          'load_covers',
          ListTile(
            leading: _lead(Icons.image_search_rounded),
            title: const Text('Load all covers now'),
            subtitle: Text(
              coverLoad.running
                  ? 'Loading ${coverLoad.done} of ${coverLoad.total}…'
                  : 'Loads covers for $missingCovers songs without one',
            ),
            trailing: coverLoad.running
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      value: coverLoad.total == 0
                          ? null
                          : coverLoad.done / coverLoad.total,
                    ),
                  )
                : null,
            onTap: _toggleCoverLoad,
          ),
        ),
      if (telegramOn)
        _anchor(
          'download_all',
          ListTile(
            leading: _lead(Icons.download_outlined),
            title: const Text('Download all'),
            subtitle: const Text('Save every song to this device'),
            enabled: !_busy,
            onTap: _downloadAll,
          ),
        ),
      _anchor(
        'save_to_phone',
        ListTile(
          leading: _lead(Icons.save_alt_rounded),
          title: const Text('Save downloaded songs to phone'),
          subtitle: const Text('Copies files to Music/TG Music'),
          enabled: !_busy,
          onTap: () => exportAllDownloadedWithUi(context, ref),
        ),
      ),
    ];
    final deviceOn = ref.watch(deviceMusicEnabledProvider);
    final deviceSongs = ref.watch(deviceSongCountProvider).value;
    final ytOn = ref.watch(youTubeEnabledProvider);
    // Sources at the top: the device, Telegram (connect, or its account and
    // chats when on) and YouTube Music. Each opens its own settings.
    final sources = <Widget>[
      _anchor(
        'device',
        ListTile(
          leading: _lead(Icons.phone_android_rounded),
          title: const Text('On this device'),
          trailing: chev,
          subtitle: Text(
            !deviceOn
                ? 'Off'
                : deviceSongs == null
                ? 'On'
                : '${songCountLabel(deviceSongs)} on this phone',
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const DeviceMusicSettingsScreen(),
            ),
          ),
        ),
      ),
      if (telegramOn) ...[
        _anchor(
          'telegram_pick_chats',
          ListTile(
            leading: _lead(Icons.library_music_outlined),
            title: const Text('Pick chats'),
            trailing: chev,
            subtitle: const Text('Choose which Telegram chats to import from'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ChatPickerScreen()),
            ),
          ),
        ),
        _anchor(
          'telegram_synced_chats',
          ListTile(
            leading: _lead(Icons.forum_rounded),
            // Not the picker above: this shows the chats already picked, with
            // their track counts and sync.
            title: const Text('Synced chats'),
            trailing: chev,
            subtitle: const Text(
              'Track counts and sync for the chats you picked',
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ChatsScreen()),
            ),
          ),
        ),
        _anchor(
          'telegram_proxy',
          ListTile(
            leading: _lead(Icons.shield_outlined),
            title: const Text('Proxy'),
            trailing: chev,
            subtitle: const Text('Use a proxy if Telegram is blocked here'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ProxySettingsScreen(),
              ),
            ),
          ),
        ),
        _anchor(
          'telegram_signout',
          ListTile(
            leading: Icon(Icons.logout, color: theme.colorScheme.error),
            title: Text(
              'Sign out',
              style: TextStyle(color: theme.colorScheme.error),
            ),
            // Telegram's own status row had no action; the state lives here.
            subtitle: const Text('Telegram is connected'),
            enabled: !_busy,
            onTap: _logOut,
          ),
        ),
        _anchor(
          'telegram_off',
          ListTile(
            leading: _lead(Icons.power_settings_new_rounded),
            title: const Text('Turn off Telegram'),
            subtitle: const Text(
              'Hides its songs. Your chats and files are kept for later.',
            ),
            onTap: _turnOffTelegram,
          ),
        ),
      ] else
        _anchor(
          'telegram_connect',
          ListTile(
            leading: _lead(Icons.send_rounded),
            title: const Text('Telegram'),
            subtitle: const Text('Off. Connect to play songs from your chats'),
            trailing: chev,
            onTap: _connectTelegram,
          ),
        ),
      _anchor(
        'youtube',
        ListTile(
          leading: _lead(Icons.play_circle_outline_rounded),
          title: const Text('YouTube Music'),
          trailing: chev,
          subtitle: Text(ytOn ? 'On' : 'Off'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const YouTubeSettingsScreen(),
            ),
          ),
        ),
      ),
    ];
    final background = ref.watch(playerBackgroundProvider);
    final blackTheme = ref.watch(blackThemeProvider);
    final look = <Widget>[
      _anchor(
        'player_background',
        ListTile(
          leading: _lead(Icons.wallpaper_rounded),
          title: const Text('Player background'),
          trailing: chev,
          subtitle: Text(playerBackgroundLabel(background)),
          onTap: () => showPlayerBackgroundDialog(context, ref),
        ),
      ),
      if (!apple)
        _anchor(
          'black_theme',
          SwitchListTile(
            secondary: _lead(Icons.contrast_rounded),
            title: const Text('Pure black theme'),
            subtitle: const Text(
              'Darker surfaces in dark mode only (saves power on OLED)',
            ),
            value: blackTheme,
            // No visible effect in light mode, so it only toggles in dark.
            onChanged: theme.brightness == Brightness.dark
                ? (v) => ref.read(blackThemeProvider.notifier).set(v)
                : null,
          ),
        ),
    ];
    final listening = <Widget>[
      _anchor(
        'stats',
        ListTile(
          leading: _lead(Icons.insights_rounded),
          title: const Text('Listening stats'),
          trailing: chev,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const StatsScreen())),
        ),
      ),
      _anchor(
        'history',
        ListTile(
          leading: _lead(Icons.history_rounded),
          title: const Text('Play history'),
          trailing: chev,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const HistoryScreen()),
          ),
        ),
      ),
    ];
    final supporter = ref.watch(supporterProvider);
    final donateWallets = ref.watch(donateWalletsProvider);
    final lyricsSettings = ref.watch(lyricsSettingsProvider);
    final lyricsOn = [
      for (final id in lyricsSettings.enabledIds)
        LyricsProviderInfo.byId(id)?.name ?? id,
    ];
    final lyricsTiles = <Widget>[
      _anchor(
        'lyrics_sources',
        ListTile(
          leading: _lead(Icons.lyrics_outlined),
          title: const Text('Lyrics sources'),
          trailing: chev,
          subtitle: Text(
            lyricsOn.isEmpty ? 'None on' : lyricsOn.join(', then '),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const LyricsSourcesScreen(),
            ),
          ),
        ),
      ),
      _anchor(
        'prefer_synced',
        SwitchListTile(
          secondary: _lead(Icons.timer_outlined),
          title: const Text('Prefer synced lyrics'),
          subtitle: const Text(
            'Keep looking in later sources when one only has plain text',
          ),
          value: lyricsSettings.preferSynced,
          onChanged: (v) =>
              ref.read(lyricsSettingsProvider.notifier).setPreferSynced(v),
        ),
      ),
    ];
    final data = <Widget>[
      _anchor(
        'recycle_bin',
        ListTile(
          leading: _lead(Icons.delete_sweep_outlined),
          title: const Text('Recycle bin'),
          trailing: chev,
          subtitle: const Text('Songs you moved out of your library'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const RecycleBinScreen()),
          ),
        ),
      ),
      _anchor('fix_song_info', const FixSongInfoTile()),
      _anchor(
        'backup',
        ListTile(
          leading: _lead(Icons.settings_backup_restore_rounded),
          title: const Text('Backup and restore'),
          trailing: chev,
          subtitle: const Text('Playlists, history and settings'),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const BackupScreen())),
        ),
      ),
    ];
    final main = <Widget>[
      if (supporter.active)
        _anchor(
          'support',
          ListTile(
            leading: _lead(Icons.favorite_rounded),
            title: const Text('Thanks for supporting!'),
            subtitle: const Text('Ads are off on this phone'),
            trailing: chev,
            onTap: () => _openSupport(),
          ),
        )
      else
        _anchor(
          'support',
          ListTile(
            leading: _lead(Icons.campaign_outlined),
            title: const Text('Remove ads'),
            // Ads show whether or not any wallet loaded, so a supporter code
            // must always be enterable.
            subtitle: Text(
              donateWallets.isNotEmpty
                  ? 'Small cards in the player that support development. Donate '
                        'or enter a supporter code to remove them.'
                  : 'Enter a supporter code to remove the cards in the player',
            ),
            trailing: chev,
            onTap: () => _openSupport(),
          ),
        ),
      _anchor(
        'diagnostics',
        ListTile(
          leading: _lead(Icons.bug_report_outlined),
          title: const Text('Diagnostics'),
          trailing: chev,
          subtitle: const Text(
            'Recent app events, to copy when reporting a problem',
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DiagnosticsScreen()),
          ),
        ),
      ),
      _anchor(
        'about',
        ListTile(
          leading: _lead(Icons.info_outline),
          title: const Text('About'),
          subtitle: const Text('Version $kAppVersion'),
          trailing: chev,
          onTap: _showAbout,
        ),
      ),
    ];
    final allowChatDelete = ref.watch(allowChatDeleteProvider);
    final dangerZone = <Widget>[
      _anchor(
        'allow_chat_delete',
        SwitchListTile(
          secondary: Icon(
            Icons.delete_forever_rounded,
            color: theme.colorScheme.error,
          ),
          title: const Text('Allow deleting songs from Telegram chats'),
          subtitle: const Text(
            'Lets you delete the original message from the chat. Cannot be undone.',
          ),
          value: allowChatDelete,
          onChanged: (v) async {
            if (!v) {
              await ref.read(allowChatDeleteProvider.notifier).set(false);
              return;
            }
            final ok = await confirmEnableChatDelete(context, ref);
            if (ok && mounted) {
              await ref.read(allowChatDeleteProvider.notifier).set(true);
            }
          },
        ),
      ),
    ];
    // Inset-grouped lists under a large "Settings" title (iOS cells in the
    // Apple style, connected tonal M3 tiles in Material).
    final lastfm = _anchor('lastfm', LastfmSettingsGroup(leadingFor: _lead));
    final query = _query.trim();
    return AppleScrollPage(
      title: 'Settings',
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
          child: AppleSearchField(
            controller: _searchCtrl,
            placeholder: 'Search settings',
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        if (query.isNotEmpty)
          SliverToBoxAdapter(
            child: SettingsSearchResults(
              query: query,
              matches: searchSettings(
                query,
                available: (e) => _rendered.contains(e.anchor),
              ),
              onOpen: _openEntry,
            ),
          )
        else
          SliverList(
            delegate: SliverChildListDelegate([
              const SizedBox(height: 8),
              AppleGroup(
                header: 'Sources',
                separatorInset: 60,
                footer: 'Telegram and YouTube Music are optional. Songs on this phone work without either.',
                children: sources,
              ),
              AppleGroup(
                header: 'Appearance',
                children: [...appearance, ...look],
              ),
              AppleGroup(header: 'Audio', separatorInset: 60, children: audio),
              AppleGroup(
                header: 'Storage',
                separatorInset: 60,
                children: storage,
              ),
              AppleGroup(
                header: 'Listening',
                separatorInset: 60,
                children: listening,
              ),
              AppleGroup(
                header: 'Lyrics',
                separatorInset: 60,
                children: lyricsTiles,
              ),
              lastfm,
              AppleGroup(header: 'Data', separatorInset: 60, children: data),
              AppleGroup(header: 'About', separatorInset: 60, children: main),
              if (telegramOn)
                AppleGroup(
                  header: 'Danger zone',
                  separatorInset: 60,
                  children: dangerZone,
                ),
            ]),
          ),
      ],
    );
  }

  Future<void> _showAbout() => showAppDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('TG Music'),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Version $kAppVersion'),
          SizedBox(height: 12),
          Text(
            'Plays audio from your Telegram chats. Not affiliated with '
            'Telegram.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            showLicensePage(
              context: context,
              applicationName: 'TG Music',
              applicationVersion: kAppVersion,
            );
          },
          child: const Text('Licenses'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  void _openSupport() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SupportScreen()));
  }

  /// Leading icon of a settings row: plain in Material, a coloured rounded
  /// square (iOS Settings look) in the Apple style.
  Widget _lead(IconData icon) => settingsLeadingIcon(context, icon);

  /// Asks, then turns Telegram off: its songs leave the library, its work
  /// stops, and every row is kept for turning it back on.
  Future<void> _turnOffTelegram() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off Telegram?'),
        content: const Text(
          'Songs from your Telegram chats leave the library and syncing stops. '
          'Nothing is deleted, so you can turn Telegram back on later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Turn off'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(telegramEnabledProvider.notifier).set(false);
  }

  void _connectTelegram() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const TelegramConnectScreen()),
    );
  }

  Future<void> _pickFade(FadeLength initial) => showTransitionsSheet(context);

  static String _fadeLabel(FadeLength length) => transitionLabel(length);

  Future<void> _pickAhead(int current) async {
    final picked = await showAppDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Download ahead'),
        children: [
          for (final option in DownloadAheadPrefs.choices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(option),
              child: Row(
                children: [
                  Expanded(child: Text(_aheadLabel(option))),
                  if (option == current)
                    const Icon(Icons.check_rounded, size: 20),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) await DownloadAheadPrefs.set(picked);
  }

  static String _aheadLabel(int count) => switch (count) {
    0 => 'Off',
    1 => 'Next song',
    _ => 'Next $count songs',
  };

  static String _presetLabel(String preset) => preset.isEmpty
      ? 'Off'
      : '${preset[0].toUpperCase()}${preset.substring(1)}';

  static String _bytesLabel(int bytes) => bytes >= 1024 * 1024 * 1024
      ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
}

/// "Cover shape" setting: a horizontal row of preview tiles, one per shape.
/// The selected shape is highlighted; a tap saves it.
class CoverShapePicker extends ConsumerWidget {
  const CoverShapePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(coverShapeProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 0, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cover shape', style: theme.textTheme.titleMedium),
          const SizedBox(height: 2),
          Text(
            'Shape of the Now Playing artwork and the mini player cover',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 16),
              itemCount: CoverShape.values.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final shape = CoverShape.values[i];
                return _CoverShapeTile(
                  shape: shape,
                  selected: shape == selected,
                  onTap: () => ref.read(coverShapeProvider.notifier).set(shape),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverShapeTile extends StatelessWidget {
  const _CoverShapeTile({
    required this.shape,
    required this.selected,
    required this.onTap,
  });

  final CoverShape shape;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Cover shape ${shape.label}',
      excludeSemantics: true,
      child: Material(
        color: selected
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 96,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 48,
                    child: ClipPath(
                      clipper: PolygonClipper(shape.polygon),
                      child: ColoredBox(color: fill),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    shape.label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Style" setting: Apple Music, Material or One UI, stored by [appStyleProvider].
class _StyleChoice extends ConsumerWidget {
  const _StyleChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(appStyleProvider);
    return _ChoiceRow<AppStyle>(
      title: 'Style',
      value: style,
      options: const [
        (AppStyle.apple, 'Apple Music'),
        (AppStyle.material, 'Material'),
        (AppStyle.oneUi, 'One UI'),
      ],
      onChanged: (v) => ref.read(appStyleProvider.notifier).set(v),
    );
  }
}

/// "Effects" setting: Full / Reduced / Off, stored by [effectsLevelProvider].
/// Reduced and Off drop blur, glow and ambient motion for speed.
class _EffectsChoice extends ConsumerWidget {
  const _EffectsChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final level = ref.watch(effectsLevelProvider);
    return _ChoiceRow<EffectsLevel>(
      title: 'Effects',
      subtitle: 'Reduced and Off turn off blur, glow and background motion to save power',
      value: level,
      options: const [
        (EffectsLevel.full, 'Full'),
        (EffectsLevel.reduced, 'Reduced'),
        (EffectsLevel.off, 'Off'),
      ],
      onChanged: (v) => ref.read(effectsLevelProvider.notifier).set(v),
    );
  }
}

/// "Accent colour" setting: the phone's Material You accent (System) or the
/// style's own. Stored by [accentSourceProvider]; System under Material.
class _AccentChoice extends ConsumerWidget {
  const _AccentChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(effectiveAccentSourceProvider);
    return _ChoiceRow<AccentSource>(
      title: 'Accent colour',
      subtitle: "From wallpaper takes colours from your phone. Style colour keeps the chosen style's own.",
      value: source,
      options: const [
        (AccentSource.system, 'From wallpaper'),
        (AccentSource.style, 'Style colour'),
      ],
      onChanged: (v) => ref.read(accentSourceProvider.notifier).set(v),
    );
  }
}

/// "Theme" setting: System, Light or Dark, stored by [themeModeProvider].
class _ThemeChoice extends ConsumerWidget {
  const _ThemeChoice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return _ChoiceRow<ThemeMode>(
      title: 'Theme',
      value: mode,
      options: const [
        (ThemeMode.system, 'System'),
        (ThemeMode.light, 'Light'),
        (ThemeMode.dark, 'Dark'),
      ],
      onChanged: (v) => ref.read(themeModeProvider.notifier).set(v),
    );
  }
}

/// A titled segmented choice row (iOS segmented control in the Apple style,
/// a [SegmentedButton] in Material).
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (context.isApple)
            AppleSegmented<T>(
              value: value,
              options: options,
              onChanged: onChanged,
            )
          else
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<T>(
                showSelectedIcon: false,
                segments: [
                  for (final (v, label) in options)
                    ButtonSegment(value: v, label: Text(label)),
                ],
                selected: {value},
                onSelectionChanged: (s) => onChanged(s.first),
              ),
            ),
        ],
      ),
    );
  }
}

const _linksChannel = MethodChannel('com.amirhosin.tg_music/links');

/// Last.fm: connect an account, scrobbling, now playing and loves. Sits under
/// the Lyrics group and uses the same grouped rows as the rest of Settings.
class LastfmSettingsGroup extends ConsumerWidget {
  const LastfmSettingsGroup({super.key, required this.leadingFor});

  /// The settings screen's leading-icon builder, so both styles match.
  final Widget Function(IconData icon) leadingFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(lastfmProvider);
    final ctrl = ref.read(lastfmProvider.notifier);
    final chev = context.isApple ? const AppleChevron() : null;
    final rows = <Widget>[
      if (!s.usingBuiltInKeys)
        _LastfmKeysTile(leadingFor: leadingFor, initial: s),
      if (!s.connected)
        ListTile(
          leading: leadingFor(Icons.graphic_eq_rounded),
          title: const Text('Connect'),
          subtitle: const Text('Scrobble what you listen to to Last.fm'),
          trailing: chev,
          onTap: () async {
            final ok = await showAppDialog<bool>(
              context: context,
              builder: (_) => const _LastfmConnectDialog(),
            );
            if (ok == true && context.mounted) {
              final name = ref.read(lastfmProvider).username;
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(
                  content: Text(
                    name == null || name.isEmpty
                        ? 'Connected to Last.fm'
                        : 'Connected to Last.fm as $name',
                  ),
                ),
              );
            }
          },
        )
      else ...[
        ListTile(
          leading: leadingFor(Icons.person_outline_rounded),
          title: Text('Connected as ${s.username ?? ''}'),
          subtitle: const Text('Open your Last.fm profile'),
          trailing: chev,
          onTap: () => _openProfile(context, s.username ?? ''),
        ),
        SwitchListTile(
          secondary: leadingFor(Icons.music_note_rounded),
          title: const Text('Scrobbling'),
          subtitle: const Text('Log songs after you have listened to them'),
          value: s.scrobbling,
          onChanged: ctrl.setScrobbling,
        ),
        SwitchListTile(
          secondary: leadingFor(Icons.sensors_rounded),
          title: const Text('Now playing'),
          subtitle: const Text('Show the song you are playing on your profile'),
          value: s.nowPlaying,
          onChanged: ctrl.setNowPlaying,
        ),
        SwitchListTile(
          secondary: leadingFor(Icons.favorite_outline_rounded),
          title: const Text('Sync loves'),
          subtitle: const Text(
            'Liking or unliking a song here does the same on Last.fm',
          ),
          value: s.syncLoves,
          onChanged: ctrl.setSyncLoves,
        ),
        if (s.pending > 0)
          ListTile(
            leading: leadingFor(Icons.schedule_rounded),
            title: Text('Pending scrobbles: ${s.pending}'),
            subtitle: const Text('Sent when Last.fm can be reached'),
          ),
        ListTile(
          leading: Icon(
            Icons.link_off_rounded,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(
            'Disconnect',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          onTap: () => _confirmDisconnect(context, ctrl),
        ),
      ],
    ];
    return AppleGroup(header: 'Last.fm', separatorInset: 60, children: rows);
  }

  Future<void> _openProfile(BuildContext context, String user) async {
    final url = 'https://www.last.fm/user/${Uri.encodeComponent(user)}';
    var opened = false;
    try {
      opened =
          await _linksChannel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('Could not open the link')));
    }
  }

  Future<void> _confirmDisconnect(
    BuildContext context,
    LastfmController ctrl,
  ) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect Last.fm?'),
        content: const Text(
          'Listens that have not been sent yet are discarded. Your Last.fm history stays.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (ok == true) await ctrl.disconnect();
  }
}

/// "Use your own API key": shown only when the build has no key pair.
class _LastfmKeysTile extends ConsumerStatefulWidget {
  const _LastfmKeysTile({required this.leadingFor, required this.initial});

  final Widget Function(IconData icon) leadingFor;
  final LastfmState initial;

  @override
  ConsumerState<_LastfmKeysTile> createState() => _LastfmKeysTileState();
}

class _LastfmKeysTileState extends ConsumerState<_LastfmKeysTile> {
  late final TextEditingController _key = TextEditingController(
    text: widget.initial.customKey,
  );
  late final TextEditingController _secret = TextEditingController(
    text: widget.initial.customSecret,
  );

  @override
  void dispose() {
    _key.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ref
        .read(lastfmProvider.notifier)
        .saveCustomKeys(_key.text, _secret.text);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('API key saved')));
  }

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      leading: widget.leadingFor(Icons.key_rounded),
      title: const Text('Use your own API key'),
      subtitle: const Text('Create one free at last.fm/api/account/create'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _key,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'API key'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _secret,
          autocorrect: false,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Shared secret'),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton(onPressed: _save, child: const Text('Save')),
        ),
      ],
    );
  }
}

/// Username and password, exchanged for a session key. Nothing else is kept.
class _LastfmConnectDialog extends ConsumerStatefulWidget {
  const _LastfmConnectDialog();

  @override
  ConsumerState<_LastfmConnectDialog> createState() =>
      _LastfmConnectDialogState();
}

class _LastfmConnectDialogState extends ConsumerState<_LastfmConnectDialog> {
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final user = _user.text.trim();
    final password = _password.text;
    if (user.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your username and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(lastfmProvider.notifier)
          .connect(username: user, password: password);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is LastfmException ? e.message : friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Connect to Last.fm'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _user,
            enabled: !_busy,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Username'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            onSubmitted: (_) => _connect(),
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _connect,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Connect'),
        ),
      ],
    );
  }
}
