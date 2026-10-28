import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/library_query.dart';
import '../../core/models/library_search.dart';
import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../../state/sort_filter_providers.dart';
import '../../state/ui_providers.dart';
import '../../state/youtube_providers.dart';
import '../screens/group_detail_screen.dart';
import '../screens/playlist_detail_screen.dart';
import '../screens/youtube/yt_search_screen.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_route.dart';
import '../theme/oneui_style.dart';
import '../util/errors.dart';
import '../util/format.dart';
import 'apple_list.dart';
import 'expressive_loader.dart';
import 'glass/liquid_glass.dart';
import 'group_tile.dart';
import 'message_view.dart';
import 'recent_searches.dart';
import 'track_actions.dart';
import 'track_tile.dart';

/// Filter chips above the results.
enum _Filter {
  all('All'),
  songs('Songs'),
  artists('Artists'),
  albums('Albums'),
  genres('Genres'),
  playlists('Playlists');

  const _Filter(this.label);
  final String label;

  Set<LibrarySection> get sections => switch (this) {
    _Filter.all => LibrarySection.values.toSet(),
    _Filter.songs => {LibrarySection.songs},
    _Filter.artists => {LibrarySection.artists},
    _Filter.albums => {LibrarySection.albums},
    _Filter.genres => {LibrarySection.genres},
    _Filter.playlists => {LibrarySection.playlists},
  };
}

/// Rows per section on the All view; a section's "See all" opens its chip.
const _previewRows = 5;

/// Rows a single-section view shows at most. Longer lists say so.
const _maxRows = 200;

/// Library search field for the header of every tab. Searches the local
/// library only (songs, artists, albums, genres, playlists), so it works
/// offline. Results open in a full-screen view with filter chips.
class LibrarySearchField extends StatelessWidget {
  const LibrarySearchField({super.key});

  @override
  Widget build(BuildContext context) {
    final apple = context.apple;
    final bar = SearchAnchor.bar(
      barHintText: 'Search library',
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
          color: context.apple?.secondaryLabel ?? context.oneUi?.secondaryLabel,
        ),
      ),
      // One body holds the chips, the sections and the recent searches. It
      // follows the field's text itself (debounced), so the chips can change
      // the results without rebuilding the suggestions.
      suggestionsBuilder: (context, controller) async => [
        _LibrarySearchBody(
          key: const ValueKey('library-search-body'),
          controller: controller,
        ),
      ],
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

/// The open search view: filter chips, recent searches when the field is
/// empty, otherwise the sectioned results for the typed text.
class _LibrarySearchBody extends ConsumerStatefulWidget {
  const _LibrarySearchBody({super.key, required this.controller});

  final SearchController controller;

  @override
  ConsumerState<_LibrarySearchBody> createState() => _LibrarySearchBodyState();
}

class _LibrarySearchBodyState extends ConsumerState<_LibrarySearchBody> {
  /// Typing waits this long before the search runs.
  static const _debounce = Duration(milliseconds: 150);

  _Filter _filter = _Filter.all;

  /// The trimmed text the shown results belong to.
  String _query = '';
  LibrarySearchResults? _results;
  Object? _error;
  Timer? _timer;

  /// Bumped per search; a result for an older search is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
    _query = widget.controller.text.trim();
    if (_query.isNotEmpty) _search();
  }

  @override
  void didUpdateWidget(covariant _LibrarySearchBody old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onTextChanged);
      widget.controller.addListener(_onTextChanged);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    _timer?.cancel();
    _timer = Timer(_debounce, () {
      if (!mounted) return;
      final text = widget.controller.text.trim();
      if (text == _query) return;
      _query = text;
      _search();
    });
  }

  void _setFilter(_Filter f) {
    if (f == _filter) return;
    setState(() => _filter = f);
    _search();
  }

  /// Runs the search for [_query] and the current filter. Local data only.
  void _search() {
    final generation = ++_generation;
    if (_query.isEmpty) {
      setState(() {
        _results = null;
        _error = null;
      });
      return;
    }
    final all = _filter == _Filter.all;
    ref
        .read(repositoryProvider)
        .search(
          _query,
          sections: _filter.sections,
          limit: all ? _previewRows : _maxRows,
        )
        .then(
          (r) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _results = r;
              _error = null;
            });
          },
          onError: (Object e) {
            if (!mounted || generation != _generation) return;
            setState(() {
              _results = null;
              _error = e;
            });
          },
        );
  }

  /// Closes the search view and runs [action] with the navigator captured
  /// before the view went away.
  void _leaveTo(void Function(NavigatorState nav) action, {String? text}) {
    final nav = Navigator.of(context);
    widget.controller.closeView(text);
    action(nav);
  }

  void _recordSearch() {
    // Fire and forget: a failed history write must not block the tap.
    ref.read(searchHistoryDaoProvider).record(_query);
  }

  @override
  Widget build(BuildContext context) {
    if (_query.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _chips(),
          RecentSearches(
            onPick: (q) {
              widget.controller.text = q;
            },
          ),
        ],
      );
    }
    final error = _error;
    if (error != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _chips(),
          MessageView(
            icon: Icons.error_outline_rounded,
            title: friendlyError(error),
          ),
        ],
      );
    }
    final results = _results;
    if (results == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _chips(),
          const SizedBox(
            height: 120,
            child: Center(child: ExpressiveLoader(size: 40)),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _chips(),
        ..._resultRows(results),
        if (ref.watch(youTubeEnabledProvider)) _youTubeRow(),
      ],
    );
  }

  /// The filter chips, in a row that scrolls sideways. Built eagerly, so
  /// every chip exists even when it is off screen.
  Widget _chips() => SizedBox(
    height: 52,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          for (final f in _Filter.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: ValueKey('library-filter-${f.name}'),
                label: Text(f.label),
                selected: _filter == f,
                showCheckmark: false,
                onSelected: (_) => _setFilter(f),
              ),
            ),
        ],
      ),
    ),
  );

  List<Widget> _resultRows(LibrarySearchResults r) {
    if (r.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.only(top: 48),
          child: MessageView(
            icon: Icons.search_off_rounded,
            title: 'No matches',
            message: 'Try a different title, artist, album, genre or playlist.',
          ),
        ),
      ];
    }
    final all = _filter == _Filter.all;
    // On the All view each section previews a few rows and offers "See all";
    // a single section shows up to [_maxRows].
    final cap = all ? _previewRows : _maxRows;
    return [
      if (r.songs.isNotEmpty || !all) ...[
        if (all) _header('Songs', 'songs', r.songTotal),
        for (var i = 0; i < r.songs.length; i++)
          _SearchResult(
            key: ValueKey(r.songs[i].id),
            track: r.songs[i],
            onTap: () {
              _recordSearch();
              final shown = r.songs;
              _leaveTo(
                (_) => ref
                    .read(playerServiceProvider)
                    .playQueue(shown, startIndex: i),
              );
            },
            onMore: () => showTrackActions(context, ref, r.songs[i]),
          ),
        if (!all && r.songTotal > r.songs.length) _moreNote(r.songTotal),
      ],
      if (r.artists.isNotEmpty || !all) ...[
        if (all) _header('Artists', 'artists', r.artists.length),
        for (final g in r.artists.take(cap))
          GroupListTile(
            key: ValueKey('artist-${g.key}'),
            group: g,
            onTap: () => _openGroup(g),
          ),
        if (!all && r.artists.length > cap) _moreNote(r.artists.length),
      ],
      if (r.albums.isNotEmpty || !all) ...[
        if (all) _header('Albums', 'albums', r.albums.length),
        for (final g in r.albums.take(cap))
          GroupListTile(
            key: ValueKey('album-${g.key}'),
            group: g,
            onTap: () => _openGroup(g),
          ),
        if (!all && r.albums.length > cap) _moreNote(r.albums.length),
      ],
      if (r.genres.isNotEmpty || !all) ...[
        if (all) _header('Genres', 'genres', r.genres.length),
        for (final g in r.genres.take(cap))
          GroupListTile(
            key: ValueKey('genre-${g.key}'),
            group: g,
            onTap: () => _openGroup(g),
          ),
        if (!all && r.genres.length > cap) _moreNote(r.genres.length),
      ],
      if (r.playlists.isNotEmpty || !all) ...[
        if (all) _header('Playlists', 'playlists', r.playlists.length),
        for (final p in r.playlists.take(cap))
          _PlaylistHitRow(
            key: ValueKey('playlist-${p.id}'),
            hit: p,
            onTap: () => _leaveTo(
              (nav) => nav.push(
                ExpressiveRoute<void>(
                  builder: (_) =>
                      PlaylistDetailScreen(playlistId: p.id, name: p.name),
                ),
              ),
            ),
          ),
        if (!all && r.playlists.length > cap) _moreNote(r.playlists.length),
      ],
    ];
  }

  void _openGroup(LibraryGroup g) {
    _recordSearch();
    _leaveTo(
      (nav) => nav.push(
        MaterialPageRoute<void>(
          builder: (_) => GroupDetailScreen(
            field: g.field,
            groupKey: g.key,
            label: g.label,
            subtitle: g.subtitle,
          ),
        ),
      ),
    );
  }

  /// A section heading. On the All view its "See all" opens that section's
  /// chip with the full list.
  Widget _header(String title, String key, int count) {
    final apple = context.isApple;
    final theme = Theme.of(context);
    final chip = _Filter.values.firstWhere((f) => f.name == key);
    return Padding(
      key: ValueKey('library-section-$key'),
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: apple
                  ? theme.textTheme.headlineSmall
                  : theme.textTheme.labelLarge,
            ),
          ),
          if (count > _previewRows)
            TextButton(
              key: ValueKey('library-see-all-$key'),
              onPressed: () => _setFilter(chip),
              child: const Text('See all'),
            ),
        ],
      ),
    );
  }

  /// Under a single section that has more rows than are shown.
  Widget _moreNote(int total) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Text(
      'Showing $_maxRows of $total. Type more to narrow the results.',
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );

  /// Opens YouTube Music search with the query. It runs only when tapped.
  Widget _youTubeRow() {
    final q = _query;
    return ListTile(
      key: const ValueKey('library-search-youtube'),
      leading: const Icon(Icons.travel_explore_rounded),
      title: Text("Search YouTube Music for '$q'"),
      onTap: () => _leaveTo(
        (nav) => nav.push(
          MaterialPageRoute<void>(
            builder: (_) => YtSearchScreen(initialQuery: q),
          ),
        ),
      ),
    );
  }
}

/// A playlist row in the results: name and song count.
class _PlaylistHitRow extends StatelessWidget {
  const _PlaylistHitRow({super.key, required this.hit, required this.onTap});

  final PlaylistHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = songCountLabel(hit.trackCount);
    if (context.isApple) {
      return AppleListRow(
        leading: const SizedBox(
          width: 52,
          height: 52,
          child: Icon(Icons.queue_music_rounded),
        ),
        title: hit.name,
        subtitle: count,
        onTap: onTap,
      );
    }
    return ListTile(
      minTileHeight: 64,
      leading: const Icon(Icons.queue_music_rounded),
      title: Text(hit.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(count),
      onTap: onTap,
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
