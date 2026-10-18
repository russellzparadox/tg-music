import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/selection_providers.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../util/errors.dart';
import '../widgets/apple_list.dart';
import '../widgets/message_view.dart';
import '../widgets/mini_player.dart';
import '../widgets/recent_searches.dart';
import '../widgets/selection_bar.dart';
import '../widgets/sync_banner.dart';
import '../widgets/track_actions.dart';
import '../widgets/track_tile.dart';
import 'genres_tab.dart';
import 'groups_tab.dart';
import 'home_tab.dart';
import 'playlists_tab.dart';
import 'settings_screen.dart';
import 'songs_tab.dart';

/// Main library shell: Home, Songs, Artists, Albums and Playlists tabs, song
/// search (Songs only), sync progress, mini player. Genres live inside the
/// Albums tab (segmented control). Chats moved to a Settings row.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// Bottom bar and rail destinations: (icon, selected icon, label). Index 0 is
/// Home and is the initial tab.
const _destinations = <(IconData, IconData, String)>[
  (Icons.home_outlined, Icons.home_rounded, 'Home'),
  (Icons.music_note_outlined, Icons.music_note_rounded, 'Songs'),
  (Icons.people_outline, Icons.people_rounded, 'Artists'),
  (Icons.album_outlined, Icons.album_rounded, 'Albums'),
  (Icons.queue_music_outlined, Icons.queue_music_rounded, 'Playlists'),
];

/// Tab index of the Songs tab, the only one with song search.
const _songsIndex = 1;

/// What the Albums tab shows: album covers or the genre/year groups.
enum _BrowseMode { albums, genres }

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _index = 0;
  _BrowseMode _browse = _BrowseMode.albums;

  /// Title row text; the Albums tab names itself after the segment shown.
  String get _title => switch (_index) {
    0 => 'Home',
    1 => 'Songs',
    2 => 'Artists',
    3 => _browse == _BrowseMode.albums ? 'Albums' : 'Genres',
    _ => 'Playlists',
  };

  /// Switches tabs. Selection belongs to the tab it started on, so leaving the
  /// tab ends it.
  void _selectTab(int i) {
    if (i != _index) ref.read(selectionProvider.notifier).clear();
    setState(() => _index = i);
  }

  /// Largest vertical scroll offset seen per tab, for the collapsing title.
  final List<double> _offsets = List.filled(_destinations.length, 0);

  Widget _tabs() => IndexedStack(
    index: _index,
    children: [
      const HomeTab(),
      const SongsTab(),
      const GroupsTab(field: GroupField.artist),
      _AlbumsOrGenres(
        mode: _browse,
        onChanged: (m) => setState(() => _browse = m),
      ),
      const PlaylistsTab(),
    ],
  );

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final before = _offsets[_index] > 24;
    _offsets[_index] = n.metrics.pixels;
    if (before != _offsets[_index] > 24) setState(() {});
    return false;
  }

  void _openSettings() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));

  /// Apple Music shell: large title that collapses to an inline one, content
  /// that scrolls under a floating blurred tab bar pill with the mini player
  /// pill just above it.
  Widget _buildApple(BuildContext context, AppleTokens t, bool selecting) {
    final mq = MediaQuery.of(context);
    final hasTrack = ref.watch(
      playerStateProvider.select((s) => s.current != null),
    );
    final wide = mq.size.width >= 600;
    final safeBottom = mq.padding.bottom;
    // Height the floating bars cover at the bottom of the content.
    final bars = wide
        ? (hasTrack ? 72.0 : 0.0) + safeBottom
        : 62 + 8 + (safeBottom > 8 ? safeBottom : 8) + (hasTrack ? 72.0 : 0.0);
    final content = Column(
      children: [
        if (selecting)
          const SelectionTopBar()
        else
          _AppleHeader(
            title: _title,
            collapsed: _offsets[_index] > 24,
            onSettings: _openSettings,
          ),
        AnimatedSize(
          duration: reduceMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _index == _songsIndex && !selecting
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _SongSearch(),
                )
              : const SizedBox(width: double.infinity),
        ),
        if (!selecting) const SyncBanner(),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: _tabs(),
          ),
        ),
      ],
    );
    final body = SafeArea(
      bottom: false,
      child: MediaQuery(
        data: mq.copyWith(padding: mq.padding.copyWith(top: 0, bottom: bars)),
        child: content,
      ),
    );
    final Widget scaffoldBody;
    if (wide) {
      scaffoldBody = Row(
        children: [
          SafeArea(
            child: NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _selectTab,
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: Icon(d.$1),
                    selectedIcon: Icon(d.$2),
                    label: Text(d.$3),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: body),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: safeBottom,
                  child: const MiniPlayer(),
                ),
              ],
            ),
          ),
        ],
      );
    } else {
      scaffoldBody = Stack(
        children: [
          Positioned.fill(child: body),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MiniPlayer(),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    safeBottom > 8 ? safeBottom : 8,
                  ),
                  child: _AppleTabBar(index: _index, onSelected: _selectTab),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(selectionProvider.notifier).clear();
      },
      child: Scaffold(backgroundColor: t.background, body: scaffoldBody),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selecting = ref.watch(selectionProvider.select((s) => s.active));
    final apple = context.apple;
    if (apple != null) return _buildApple(context, apple, selecting);
    final content = Column(
      children: [
        // While songs are selected the title row becomes the selection bar.
        if (selecting)
          const SelectionTopBar()
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: reduceMotion(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 250),
                    child: Align(
                      key: ValueKey(_index),
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        _title,
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        // Search only where it works: songs.
        AnimatedSize(
          duration: reduceMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _index == _songsIndex && !selecting
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _SongSearch(),
                )
              : const SizedBox(width: double.infinity),
        ),
        if (!selecting) const SyncBanner(),
        Expanded(child: _tabs()),
      ],
    );

    // Back clears a selection first; only then does it leave the screen.
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(selectionProvider.notifier).clear();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 600) {
            return Scaffold(
              body: SafeArea(
                child: Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _index,
                      onDestinationSelected: _selectTab,
                      labelType: NavigationRailLabelType.all,
                      destinations: [
                        for (final d in _destinations)
                          NavigationRailDestination(
                            icon: Icon(d.$1),
                            selectedIcon: Icon(d.$2),
                            label: Text(d.$3),
                          ),
                      ],
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(child: content),
                          const MiniPlayer(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          return Scaffold(
            appBar: null,
            body: SafeArea(child: content),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MiniPlayer(),
                NavigationBar(
                  selectedIndex: _index,
                  onDestinationSelected: _selectTab,
                  destinations: [
                    for (final d in _destinations)
                      NavigationDestination(
                        icon: Icon(d.$1),
                        selectedIcon: Icon(d.$2),
                        label: d.$3,
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Apple-style tab title: 34 bold at rest, a centered 17 semibold inline
/// title with a hairline once the list has scrolled; Settings at the end.
class _AppleHeader extends StatelessWidget {
  const _AppleHeader({
    required this.title,
    required this.collapsed,
    required this.onSettings,
  });

  final String title;
  final bool collapsed;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final t = context.apple!;
    final theme = Theme.of(context);
    final d = reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedContainer(
      duration: d,
      curve: Curves.easeOutCubic,
      height: collapsed ? 44 : 96,
      decoration: BoxDecoration(
        color: t.background,
        border: Border(
          bottom: BorderSide(
            color: collapsed ? t.separator : Colors.transparent,
            width: 0.5,
          ),
        ),
      ),
      child: Stack(
        children: [
          PositionedDirectional(
            start: 16,
            end: 60,
            bottom: 6,
            child: AnimatedOpacity(
              duration: d,
              opacity: collapsed ? 0 : 1,
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineLarge,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: 44,
                child: Center(
                  child: AnimatedOpacity(
                    duration: d,
                    opacity: collapsed ? 1 : 0,
                    child: Text(title, style: theme.textTheme.titleMedium),
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 4,
            child: IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: onSettings,
            ),
          ),
        ],
      ),
    );
  }
}

/// Floating pill tab bar: blurred translucent material with a hairline,
/// icon over a 10 pt label, accent when selected.
class _AppleTabBar extends StatelessWidget {
  const _AppleTabBar({required this.index, required this.onSelected});

  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.apple!;
    final theme = Theme.of(context);
    return AppleBlur(
      radius: BorderRadius.circular(31),
      border: true,
      shadow: true,
      child: SizedBox(
        height: 62,
        child: Row(
          children: [
            for (var i = 0; i < _destinations.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == index,
                  label: _destinations[i].$3,
                  excludeSemantics: true,
                  onTap: () => onSelected(i),
                  child: InkResponse(
                    onTap: () => onSelected(i),
                    radius: 36,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          i == index
                              ? _destinations[i].$2
                              : _destinations[i].$1,
                          size: 26,
                          color: i == index ? t.accent : t.secondaryLabel,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _destinations[i].$3,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: i == index ? t.accent : t.secondaryLabel,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Albums tab body: a segmented "Albums / Genres" control above the grid.
/// The Genres segment keeps its own Genres / Years toggle, so Years stays
/// reachable from here.
class _AlbumsOrGenres extends StatelessWidget {
  const _AlbumsOrGenres({required this.mode, required this.onChanged});

  final _BrowseMode mode;
  final ValueChanged<_BrowseMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: context.isApple
              ? AppleSegmented<_BrowseMode>(
                  value: mode,
                  options: const [
                    (_BrowseMode.albums, 'Albums'),
                    (_BrowseMode.genres, 'Genres'),
                  ],
                  onChanged: onChanged,
                )
              : SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_BrowseMode>(
                    style: SegmentedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    segments: const [
                      ButtonSegment(
                        value: _BrowseMode.albums,
                        label: Text('Albums'),
                        icon: Icon(Icons.album_outlined),
                      ),
                      ButtonSegment(
                        value: _BrowseMode.genres,
                        label: Text('Genres'),
                        icon: Icon(Icons.category_outlined),
                      ),
                    ],
                    selected: {mode},
                    onSelectionChanged: (s) => onChanged(s.first),
                  ),
                ),
        ),
        Expanded(
          child: switch (mode) {
            _BrowseMode.albums => const GroupsTab(
              field: GroupField.album,
              asGrid: true,
            ),
            _BrowseMode.genres => const GenresTab(),
          },
        ),
      ],
    );
  }
}

/// Searches all songs; picking a result plays from that result list. The
/// full-screen view uses the same surface, rows and empty states as Songs.
class _SongSearch extends ConsumerWidget {
  const _SongSearch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SearchAnchor.bar(
      barHintText: context.isApple ? 'Search' : 'Search songs',
      barLeading: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Icon(
          Icons.search_rounded,
          size: context.isApple ? 20 : null,
          color: context.apple?.secondaryLabel,
        ),
      ),
      suggestionsBuilder: (context, controller) async {
        final text = controller.text.trim();
        if (text.isEmpty) {
          return [
            RecentSearches(
              onPick: (q) {
                controller.text = q;
              },
            ),
          ];
        }
        try {
          final results = await ref
              .read(repositoryProvider)
              .tracks(LibraryQuery(search: text));
          if (results.isEmpty) {
            return const [
              Padding(
                padding: EdgeInsets.only(top: 64),
                child: MessageView(
                  icon: Icons.search_off_rounded,
                  title: 'No songs match',
                  message: 'Try a different title, artist or album.',
                ),
              ),
            ];
          }
          final shown = results.take(50).toList();
          return [
            for (var i = 0; i < shown.length; i++)
              _SearchResult(
                key: ValueKey(shown[i].id),
                track: shown[i],
                onTap: () {
                  // Fire and forget: a failed history write must not block play.
                  ref.read(searchHistoryDaoProvider).record(text);
                  controller.closeView(null);
                  ref
                      .read(playerServiceProvider)
                      .playQueue(shown, startIndex: i);
                },
                onMore: () => showTrackActions(context, ref, shown[i]),
              ),
          ];
        } catch (e) {
          return [
            Padding(
              padding: const EdgeInsets.only(top: 64),
              child: MessageView(
                icon: Icons.error_outline_rounded,
                title: friendlyError(e),
              ),
            ),
          ];
        }
      },
    );
  }
}

/// A search result: the same [TrackTile] as the Songs list, so the playing
/// track and live downloads show here too.
class _SearchResult extends ConsumerWidget {
  const _SearchResult({
    super.key,
    required this.track,
    required this.onTap,
    required this.onMore,
  });

  final Track track;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TrackTile(
      track: track,
      isCurrent: track.id == ref.watch(currentTrackIdProvider),
      download: ref.watch(downloadsByFileProvider)[track.fileId],
      onTap: onTap,
      onMore: onMore,
    );
  }
}
