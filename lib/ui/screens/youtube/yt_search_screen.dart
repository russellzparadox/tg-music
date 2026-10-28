import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../state/youtube_providers.dart';
import '../../../youtube/innertube/music_api.dart';
import '../../../youtube/models.dart';
import '../../theme/apple_style.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/list_skeleton.dart';
import '../../widgets/message_view.dart';
import '../../widgets/youtube/yt_widgets.dart';
import 'yt_status_views.dart';

/// YouTube Music search: suggestions while typing, then results in four tabs
/// (Songs, Albums, Artists, Playlists).
class YtSearchScreen extends ConsumerStatefulWidget {
  const YtSearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  ConsumerState<YtSearchScreen> createState() => _YtSearchScreenState();
}

class _YtSearchScreenState extends ConsumerState<YtSearchScreen> {
  late final TextEditingController _controller;
  Timer? _debounce;

  /// The query whose results are shown (empty: suggestions only).
  String _submitted = '';

  /// The typed text whose suggestions are fetched (debounced).
  String _suggestFor = '';

  /// The last suggestions that arrived, kept on screen while the next load.
  List<String> _lastSuggestions = const [];

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _submitted = widget.initialQuery.trim();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    // Typing a different query leaves the old results behind.
    if (_submitted.isNotEmpty && value.trim() != _submitted) {
      setState(() => _submitted = '');
    }
    if (value.trim().isEmpty) {
      setState(() => _suggestFor = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _suggestFor = value.trim());
    });
  }

  void _submit(String value) {
    final q = value.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _submitted = q;
      _suggestFor = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pill = OutlineInputBorder(
      borderRadius: BorderRadius.circular(22),
      borderSide: BorderSide.none,
    );
    return Scaffold(
      appBar: AppBar(
        title: SizedBox(
          height: 44,
          child: TextField(
            controller: _controller,
            autofocus: _submitted.isEmpty,
            textInputAction: TextInputAction.search,
            onChanged: _onChanged,
            onSubmitted: _submit,
            decoration: InputDecoration(
              hintText: 'Songs, albums, artists',
              filled: true,
              fillColor: context.apple?.fill ?? scheme.surfaceContainerHigh,
              isCollapsed: false,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              constraints: const BoxConstraints.tightFor(height: 44),
              border: pill,
              enabledBorder: pill,
              focusedBorder: pill,
              hintStyle: theme.textTheme.titleMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              suffixIcon: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (_, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _controller.clear();
                          if (_submitted.isNotEmpty) {
                            setState(() => _submitted = '');
                          }
                          _onChanged('');
                        },
                      ),
              ),
            ),
            style: theme.textTheme.titleMedium,
          ),
        ),
      ),
      body: _submitted.isEmpty ? _suggestions() : _results(_submitted),
    );
  }

  Widget _suggestions() {
    if (_suggestFor.isEmpty) {
      return const MessageView(
        icon: Icons.search_rounded,
        title: 'Search YouTube Music',
        message: 'Songs, albums, artists and playlists.',
      );
    }
    final suggestions = ref.watch(ytSuggestionsProvider(_suggestFor));
    return suggestions.when(
      loading: () => Column(
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _suggestionList(_lastSuggestions)),
        ],
      ),
      error: (_, _) => ListView(
        padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
        children: const [
          ListTile(
            leading: Icon(Icons.cloud_off_rounded),
            title: Text('Suggestions unavailable'),
          ),
        ],
      ),
      data: (items) {
        _lastSuggestions = items;
        return _suggestionList(items);
      },
    );
  }

  Widget _suggestionList(List<String> items) => ListView(
    padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
    children: [
      for (final s in items)
        ListTile(
          leading: const Icon(Icons.search_rounded),
          title: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () {
            _controller.text = s;
            _submit(s);
          },
        ),
    ],
  );

  Widget _results(String query) {
    return DefaultTabController(
      length: 4,
      child: Column(
        children: [
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Songs'),
              Tab(text: 'Albums'),
              Tab(text: 'Artists'),
              Tab(text: 'Playlists'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _SongResults(query: query),
                _ItemResults(query: query, filter: YtSearchFilter.albums),
                _ItemResults(query: query, filter: YtSearchFilter.artists),
                _ItemResults(query: query, filter: YtSearchFilter.playlists),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Songs tab: rows that play the results as a queue.
class _SongResults extends ConsumerWidget {
  const _SongResults({required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (query, YtSearchFilter.songs);
    final async = ref.watch(ytSearchProvider(key));
    return async.when(
      loading: () => const ListSkeleton(),
      error: (e, _) => Center(
        child: YtFailedView(
          error: e,
          onRetry: () => ref.invalidate(ytSearchProvider(key)),
        ),
      ),
      data: (result) {
        final tracks = [for (final s in result.songs) Track.fromYtSong(s)];
        if (tracks.isEmpty) return _noResults(query);
        return ListView.builder(
          padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
          itemCount: tracks.length,
          itemBuilder: (_, i) => YtSongRow(tracks: tracks, index: i),
        );
      },
    );
  }
}

/// Albums, artists or playlists: rows that open the page.
class _ItemResults extends ConsumerWidget {
  const _ItemResults({required this.query, required this.filter});

  final String query;
  final YtSearchFilter filter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (query, filter);
    final async = ref.watch(ytSearchProvider(key));
    return async.when(
      loading: () => const ListSkeleton(),
      error: (e, _) => Center(
        child: YtFailedView(
          error: e,
          onRetry: () => ref.invalidate(ytSearchProvider(key)),
        ),
      ),
      data: (result) {
        final items = <YtItem>[
          ...result.albums,
          ...result.artists,
          ...result.playlists,
        ];
        final visible = switch (filter) {
          YtSearchFilter.albums => result.albums,
          YtSearchFilter.artists => result.artists,
          YtSearchFilter.playlists => result.playlists,
          _ => items,
        };
        if (visible.isEmpty) return _noResults(query);
        return ListView.builder(
          padding: EdgeInsets.only(bottom: 16 + context.appleBottomInset),
          itemCount: visible.length,
          itemBuilder: (_, i) => YtItemRow(
            item: visible[i],
            onTap: () => openYtItem(context, ref, visible, i),
          ),
        );
      },
    );
  }
}

/// One album, artist or playlist as a list row.
class YtItemRow extends StatelessWidget {
  const YtItemRow({super.key, required this.item, required this.onTap});

  final YtItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, cover) = ytItemLabels(item);
    final round = item is YtArtist;
    return ListTile(
      leading: CoverArt(url: cover, size: 52, radius: round ? 26 : 8),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle.isEmpty
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
    );
  }
}

Widget _noResults(String query) => MessageView(
  icon: Icons.search_off_rounded,
  title: 'No results',
  message: 'Nothing matched "$query".',
);
