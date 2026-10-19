import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../state/selection_providers.dart';
import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/oneui_style.dart';
import '../widgets/apple_list.dart';
import '../widgets/glass/glass_motion.dart';
import '../widgets/glass/glass_tab_bar.dart';
import '../widgets/floating_tab_bar.dart';
import '../widgets/mini_player.dart';
import '../widgets/oneui_shell.dart';
import '../widgets/library_search.dart';
import '../widgets/selection_bar.dart';
import '../widgets/sync_banner.dart';
import 'genres_tab.dart';
import 'groups_tab.dart';
import 'home_tab.dart';
import 'playlists_tab.dart';
import 'settings_screen.dart';
import 'songs_tab.dart';

/// Main library shell: Home, Songs, Artists, Albums and Playlists tabs, song
/// library search (every tab), sync progress, mini player. Genres live inside the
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

/// What the Albums tab shows: album covers or the genre/year groups.
enum _BrowseMode { albums, genres }

class _HomeScreenState extends ConsumerState<HomeScreen>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  /// The tab bar is shrunk to a compact pill (scrolling down) and the mini
  /// player sits inline next to it.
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
      if (!reduceMotion(context)) {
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
    // Switching tabs cross-fades and slides a little in the direction of
    // travel.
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

  /// Each tab sees the header (top) and the floating bars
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
    if (n is ScrollUpdateNotification) {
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

  /// Height of the control that lives in the header under the title: the
  /// library search field on every tab, plus the Albums/Genres switch on the
  /// Albums tab.
  double _accessoryHeight(int i) {
    final apple = context.isApple;
    final search = apple ? 44.0 : 64.0;
    return switch (i) {
      // The stacked field and switch measure 8 px more than their parts.
      3 => search + (apple ? 48 : 52) + 8,
      _ => search,
    };
  }

  /// The library search field sits under the title on every tab; the Albums
  /// tab puts its Albums/Genres switch below it.
  Widget? _accessory() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: LibrarySearchField(),
      ),
      if (_index == 3)
        Padding(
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
    ],
  );

  /// Gap under the floating bars: the Apple pill hugs the gesture inset
  /// (at least 8); Material sits 8 above it.
  double _bottomMargin(MediaQueryData mq) {
    final inset = mq.padding.bottom;
    // One UI: the bar is flat and runs to the bottom edge.
    if (context.isOneUi) return 0;
    if (!context.isApple) return inset + 8;
    return inset > 8 ? inset : 8;
  }

  /// Shell shared by both styles: large title that collapses to an inline
  /// one, content that scrolls under a floating tab bar pill (glass in the
  /// Apple style, a tonal M3 surface in Material) with the mini player pill
  /// just above it.
  Widget _buildShell(BuildContext context, AppleTokens t, bool selecting) {
    final mq = MediaQuery.of(context);
    final tabBarHeight = context.isOneUi
        ? OneUiTabBar.fullHeight + mq.padding.bottom
        : context.isApple
        ? GlassTabBar.fullHeight
        : FloatingTabBar.fullHeight;
    final hasTrack = ref.watch(
      playerStateProvider.select((s) => s.current != null),
    );
    final wide = mq.size.width >= 600;
    final safeBottom = mq.padding.bottom;
    // Height the floating bars cover at the bottom of the content.
    final bars = wide
        ? (hasTrack ? 72.0 : 0.0) + safeBottom
        : tabBarHeight +
              (context.isOneUi ? 0 : 8) +
              _bottomMargin(mq) +
              (hasTrack ? 72.0 : 0.0);
    final safeTop = mq.padding.top;
    // Header height at rest per tab: status bar + large title + accessory
    // (song search, Albums/Genres switch). Lists inset by it.
    final tops = [
      for (var i = 0; i < _destinations.length; i++)
        safeTop +
            _AppleHeader.restingTitle(context, safeTop) +
            _accessoryHeight(i),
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
                safeTop +
                _AppleHeader.restingTitle(context, safeTop) +
                _accessoryHeight(_index),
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
      final b = _bottomMargin(mq);
      final oneUi = context.isOneUi;
      scaffoldBody = Stack(
        children: [
          Positioned.fill(child: body),
          // Floating glass: tab bar pill and mini player. Scrolling down
          // springs the tab bar to a compact pill and slides the mini player
          // inline beside it; scrolling up restores both.
          Positioned.fill(
            child: SpringValue(
              // One UI's bar does not minimise, so the mini player stays full.
              value: _minimized && !oneUi ? 1 : 0,
              spring: AppleMotion.soft,
              builder: (context, m, _, _) {
                const gap = 8.0;
                final compactMini = 16 + GlassTabBar.compactWidth + gap;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: oneUi ? 0 : 16,
                      right: oneUi ? 0 : 16,
                      bottom: b,
                      child: oneUi
                          ? OneUiTabBar(
                              items: _destinations,
                              index: _index,
                              onSelected: _selectTab,
                            )
                          : context.isApple
                          ? GlassTabBar(
                              items: _destinations,
                              index: _index,
                              onSelected: _selectTab,
                              minimized: m,
                              onExpand: () => setState(() {
                                _minimized = false;
                                _travel = 0;
                              }),
                            )
                          : FloatingTabBar(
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
                        bottom: lerpDouble(b + tabBarHeight, b, m)!,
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
    final selecting = ref.watch(selectionProvider.select((s) => s.active));
    return _buildShell(context, context.layoutTokens, selecting);
  }
}

/// Header floating over the tabs: a 34 bold large title
/// that collapses (scales and fades into a centered 17 semibold inline title)
/// as the active list scrolls, with an optional [accessory] (song search,
/// Albums/Genres switch) pinned underneath. Its backdrop (glass in Apple style, a tonal surface in Material) fades in once the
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

  /// Title area at rest, excluding the status bar. One UI's tall header is a
  /// fraction of the screen; the other styles keep [titleExpanded].
  static double restingTitle(BuildContext context, double safeTop) =>
      context.isOneUi && oneUiTallHeader(context)
      ? oneUiRestingTitle(context, safeTop)
      : titleExpanded;

  final String title;
  final ValueListenable<double> offset;
  final double safeTop;
  final Widget? accessory;
  final double accessoryHeight;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    if (context.isOneUi && oneUiTallHeader(context)) return _oneUi(context);
    final theme = Theme.of(context);
    final range = titleExpanded - _titleCollapsed;
    final settings = IconButton(
      tooltip: 'Settings',
      icon: const Icon(Icons.settings_outlined),
      onPressed: onSettings,
    );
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
                  child: context.isApple
                      ? Pressable(child: settings)
                      : settings,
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

  Widget _oneUi(BuildContext context) {
    final t = context.layoutTokens;
    final expanded = restingTitle(context, safeTop);
    const collapsed = OneUiTitleBar.toolbar;
    final range = expanded - collapsed;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: accessoryHeight),
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, acc, _) => ValueListenableBuilder<double>(
        valueListenable: offset,
        builder: (context, off, _) {
          final collapse = range <= 0 ? 1.0 : (off / range).clamp(0.0, 1.0);
          final titleH = safeTop + expanded - range * collapse;
          return SizedBox(
            height: titleH + acc,
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: titleH,
                  child: OneUiTitleBar(
                    title: title,
                    collapse: collapse,
                    height: titleH,
                    top: safeTop,
                    actions: [
                      IconButton(
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: onSettings,
                      ),
                    ],
                  ),
                ),
                if (accessory != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: acc,
                    child: ColoredBox(
                      color: t.background,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.bottomCenter,
                          minHeight: 0,
                          maxHeight: accessoryHeight,
                          child: accessory,
                        ),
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
        // The switch lives in the header.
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
