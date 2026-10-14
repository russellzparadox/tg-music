import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';
import '../util/errors.dart';
import '../util/format.dart';
import '../widgets/cover_art.dart';
import '../widgets/mini_player.dart';
import '../widgets/sync_banner.dart';
import '../widgets/track_actions.dart';
import 'chats_tab.dart';
import 'genres_tab.dart';
import 'groups_tab.dart';
import 'settings_screen.dart';
import 'songs_tab.dart';

/// Main library shell: song search, sync progress, five tabs, mini player.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// Bottom bar and rail destinations: (icon, selected icon, label).
const _destinations = <(IconData, IconData, String)>[
  (Icons.music_note_outlined, Icons.music_note_rounded, 'Songs'),
  (Icons.people_outline, Icons.people_rounded, 'Artists'),
  (Icons.album_outlined, Icons.album_rounded, 'Albums'),
  (Icons.category_outlined, Icons.category_rounded, 'Genres'),
  (Icons.forum_outlined, Icons.forum_rounded, 'Chats'),
];

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _index = 0;

  static const _titles = ['Songs', 'Artists', 'Albums', 'Genres', 'Chats'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
      children: [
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
                      _titles[_index],
                      style: theme.textTheme.headlineMedium,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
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
          child: _index == 0
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _SongSearch(),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SyncBanner(),
        Expanded(
          child: IndexedStack(
            index: _index,
            children: const [
              SongsTab(),
              GroupsTab(field: GroupField.artist),
              GroupsTab(field: GroupField.album, asGrid: true),
              GenresTab(),
              ChatsTab(),
            ],
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 600) {
          return Scaffold(
            body: SafeArea(
              child: Row(children: [
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: (i) => setState(() => _index = i),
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
                  child: Column(children: [
                    Expanded(child: content),
                    const MiniPlayer(),
                  ]),
                ),
              ]),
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
                onDestinationSelected: (i) => setState(() => _index = i),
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
    );
  }
}

/// Searches all songs; picking a result plays from that result list.
class _SongSearch extends ConsumerWidget {
  const _SongSearch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SearchAnchor.bar(
      barHintText: 'Search songs',
      barLeading: const Padding(
        padding: EdgeInsets.only(left: 8),
        child: Icon(Icons.search_rounded),
      ),
      suggestionsBuilder: (context, controller) async {
        final text = controller.text.trim();
        if (text.isEmpty) return const <Widget>[];
        try {
          final results = await ref
              .read(repositoryProvider)
              .tracks(LibraryQuery(search: text));
          if (results.isEmpty) {
            return [const ListTile(title: Text('No songs match'))];
          }
          final shown = results.take(50).toList();
          return [
            for (var i = 0; i < shown.length; i++)
              _SearchResult(
                track: shown[i],
                onTap: () {
                  controller.closeView(null);
                  ref
                      .read(playerServiceProvider)
                      .playQueue(shown, startIndex: i);
                },
                onMore: () => showTrackActions(context, ref, shown[i]),
              ),
          ];
        } catch (e) {
          return [ListTile(title: Text(friendlyError(e)))];
        }
      },
    );
  }
}

class _SearchResult extends StatelessWidget {
  const _SearchResult({
    required this.track,
    required this.onTap,
    required this.onMore,
  });

  final Track track;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: CoverArt(path: track.coverPath, size: 40, radius: Corners.m),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        trackSubtitle(track),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: 'More',
        icon: const Icon(Icons.more_vert),
        onPressed: onMore,
      ),
      onTap: onTap,
    );
  }
}
