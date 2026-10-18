import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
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
import '../widgets/glass/glass_motion.dart';
import '../widgets/glass/glass_tab_bar.dart';
import '../widgets/glass/liquid_glass.dart';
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

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  /// Apple style: the tab bar is shrunk to a compact pill (scrolling down) and
  /// the mini player sits inline next to it.
  bool _minimized = false;

  /// Direction the last tab switch travelled (+1 = to the right), for the
  /// slide of the cross-fade.
  int _slide = 1;

  /// Accumulated scroll travel in the current direction (px).
  double _travel = 0;

  /// Drives the tab switch cross-fade; finite.
  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );

  /// Vertical scroll offset of the active tab; drives the glass header.
  final ValueNotifier<double> _offset = ValueNotifier(0);

  @override
  void dispose() {
    _offset.dispose();
    _tabAnim.dispose();
    super.dispose();
  }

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
    if (i != _index) {
      ref.read(selectionProvider.notifier).clear();
      _slide = i > _index ? 1 : -1;
      _travel = 0;
      if (context.isApple && !reduceMotion(context)) {
        _tabAnim.forward(from: 0);
      }
    }
    _offset.value = _offsets[i];
    setState(() {
      _index = i;
      _minimized = false;
    });
  }

  /// Largest vertical scroll offset seen per tab, for the collapsing title.
  final List<double> _offsets = List.filled(_destinations.length, 0);

  Widget _tabs([List<double>? tops, double bottom = 0]) {
    final stack = _tabStack(tops, bottom);
    if (!context.isApple) return stack;
    // Apple style: switching tabs cross-fades and slides a little in the
    // direction of travel.
    return AnimatedBuilder(
      animation: _tabAnim,
      child: stack,
      builder: (context, child) {
        final v = Curves.easeOutCubic.transform(_tabAnim.value);
        if (v >= 1) return child!;
        return Opacity(
          opacity: v,
          child: Transform.translate(
            offset: Offset(_slide * 28 * (1 - v), 0),
            child: child,
          ),
        );
      },
    );
  }

  /// Apple style: each tab sees the glass header (top) and the floating bars
  /// (bottom) as MediaQuery padding, so its list pads itself and scrolls
  /// beneath them.
  Widget _inset(double? top, double bottom, Widget child) {
    if (top == null) return child;
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(
        padding: mq.padding.copyWith(top: top, bottom: bottom),
      ),
      child: child,
    );
  }

  Widget _tabStack(List<double>? tops, double bottom) => IndexedStack(
    index: _index,
    children: [
      for (final (i, tab) in [
        const HomeTab(),
        const SongsTab(),
        const GroupsTab(field: GroupField.artist),
        _AlbumsOrGenres(
          mode: _browse,
          onChanged: (m) => setState(() => _browse = m),
        ),
        const PlaylistsTab(),
      ].indexed)
        _inset(tops?[i], bottom, tab),
    ],
  );

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    _offsets[_index] = n.metrics.pixels;
    _offset.value = n.metrics.pixels < 0 ? 0 : n.metrics.pixels;
    var rebuild = false;
    // Tab bar minimise: scrolling down shrinks it, scrolling up (or reaching
    // the top) restores it. Overscroll bounce is ignored.
    if (n is ScrollUpdateNotification && context.isApple) {
      final px = n.metrics.pixels;
      final delta = n.scrollDelta ?? 0;
      final inRange = px > 0 && px < n.metrics.maxScrollExtent;
      if (px <= 12) {
        if (_minimized) {
          _minimized = false;
          rebuild = true;
        }
        _travel = 0;
      } else if (inRange || delta != 0) {
        if ((delta > 0) != (_travel > 0)) _travel = 0;
        _travel += delta;
        if (!_minimized && _travel > 16) {
          _minimized = true;
          rebuild = true;
        } else if (_minimized && _travel < -10) {
          _minimized = false;
          rebuild = true;
        }
      }
    }
    if (rebuild) setState(() {});
    return false;
  }

  void _openSettings() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));

  /// Height of the control that lives in the glass header under the title.
  double _accessoryHeight(int i) => switch (i) {
    _songsIndex => 44,
    3 => 48,
    _ => 0,
  };

  Widget? _accessory() => switch (_index) {
    _songsIndex => const Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: _SongSearch(),
    ),
    3 => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: AppleSegmented<_BrowseMode>(
        value: _browse,
        options: const [
          (_BrowseMode.albums, 'Albums'),
          (_BrowseMode.genres, 'Genres'),
        ],
        onChanged: (m) => setState(() => _browse = m),
      ),
    ),
    _ => null,
  };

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
    final safeTop = mq.padding.top;
    // Header height at rest per tab: status bar + large title + accessory
    // (song search, Albums/Genres switch). Lists inset by it.
    final tops = [
      for (var i = 0; i < _destinations.length; i++)
        safeTop + _AppleHeader.titleExpanded + _accessoryHeight(i),
    ];
    final body = Stack(
      children: [
        Positioned.fill(
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: _tabs(tops, bars),
          ),
        ),
        if (!selecting)
          Positioned(
            top:
                safeTop + _AppleHeader.titleExpanded + _accessoryHeight(_index),
            left: 0,
            right: 0,
            child: const SyncBanner(),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: selecting
              ? ColoredBox(
                  color: t.background,
                  child: Padding(
                    padding: EdgeInsets.only(top: safeTop),
                    child: const SelectionTopBar(),
                  ),
                )
              : _AppleHeader(
                  title: _title,
                  offset: _offset,
                  safeTop: safeTop,
                  accessoryHeight: _accessoryHeight(_index),
                  accessory: _accessory(),
                  onSettings: _openSettings,
                ),
        ),
      ],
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
      final b = safeBottom > 8 ? safeBottom : 8.0;
      scaffoldBody = Stack(
        children: [
          Positioned.fill(child: body),
          // Floating glass: tab bar pill and mini player. Scrolling down
          // springs the tab bar to a compact pill and slides the mini player
          // inline beside it; scrolling up restores both.
          Positioned.fill(
            child: SpringValue(
              value: _minimized ? 1 : 0,
              spring: AppleMotion.soft,
              builder: (context, m, _, _) {
                const gap = 8.0;
                final compactMini = 16 + GlassTabBar.compactWidth + gap;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: b,
                      child: GlassTabBar(
                        items: _destinations,
                        index: _index,
                        onSelected: _selectTab,
                        minimized: m,
                        onExpand: () => setState(() {
                          _minimized = false;
                          _travel = 0;
                        }),
                      ),
                    ),
                    if (hasTrack)
                      Positioned(
                        left: lerpDouble(0, compactMini, m)!,
                        right: lerpDouble(0, 16, m)!,
                        bottom: lerpDouble(b + GlassTabBar.fullHeight, b, m)!,
                        child: MiniPlayer(minimize: m.clamp(0.0, 1.0)),
                      ),
                  ],
                );
              },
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

/// Apple-style glass header floating over the tabs: a 34 bold large title
/// that collapses (scales and fades into a centered 17 semibold inline title)
/// as the active list scrolls, with an optional [accessory] (song search,
/// Albums/Genres switch) pinned underneath. Its glass fades in once the
/// content has scrolled beneath it, like [AppleNavBar]; Settings at the end.
/// Driven by the scroll [offset], so nothing relayouts: the lists are inset by
/// the header's resting height and scroll under it.
class _AppleHeader extends StatelessWidget {
  const _AppleHeader({
    required this.title,
    required this.offset,
    required this.safeTop,
    required this.accessory,
    required this.accessoryHeight,
    required this.onSettings,
  });

  /// Large title area at rest.
  static const double titleExpanded = 96;
  static const double _titleCollapsed = 44;

  final String title;
  final ValueListenable<double> offset;
  final double safeTop;
  final Widget? accessory;
  final double accessoryHeight;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final range = titleExpanded - _titleCollapsed;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: accessoryHeight),
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, acc, _) => ValueListenableBuilder<double>(
        valueListenable: offset,
        builder: (context, off, _) {
          final collapse = (off / range).clamp(0.0, 1.0);
          final inline = ((collapse - 0.6) / 0.4).clamp(0.0, 1.0);
          // Glass once content is under it: after the title has collapsed.
          final glass = ((off - range * 0.8) / 16).clamp(0.0, 1.0);
          final titleH = titleExpanded - range * collapse;
          return SizedBox(
            height: safeTop + titleH + acc,
            child: Stack(
              children: [
                Positioned.fill(child: AppleGlassBackdrop(amount: glass)),
                Positioned(
                  top: safeTop,
                  left: 0,
                  right: 0,
                  height: _titleCollapsed,
                  child: Center(
                    child: Opacity(
                      opacity: inline,
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: AppleTokens.edge,
                  end: 60,
                  bottom: acc + 6,
                  child: Opacity(
                    opacity: (1 - collapse * 1.6).clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: 1 - 0.14 * collapse,
                      alignment: Alignment.bottomLeft,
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
                ),
                PositionedDirectional(
                  top: safeTop,
                  end: 4,
                  child: Pressable(
                    child: IconButton(
                      tooltip: 'Settings',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: onSettings,
                    ),
                  ),
                ),
                if (accessory != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: acc,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.bottomCenter,
                        minHeight: 0,
                        maxHeight: accessoryHeight,
                        child: accessory,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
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
        // Apple style: the switch lives in the glass header instead.
        if (!context.isApple)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: SizedBox(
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
    final apple = context.apple;
    final bar = SearchAnchor.bar(
      barHintText: context.isApple ? 'Search' : 'Search songs',
      // Apple style: the glass capsule behind draws the field.
      barBackgroundColor: apple == null
          ? null
          : const WidgetStatePropertyAll(Colors.transparent),
      barShape: apple == null
          ? null
          : WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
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
    if (apple == null) return bar;
    return LiquidGlass(
      radius: BorderRadius.circular(18),
      blur: 0,
      shadow: false,
      tint: apple.fill,
      child: bar,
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
