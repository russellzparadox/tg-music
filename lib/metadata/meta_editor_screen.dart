import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../ui/util/errors.dart';
import '../ui/widgets/cover_art.dart';
import '../ui/widgets/form_field_style.dart';
import '../ui/widgets/oneui_dialog.dart';
import 'meta_candidate.dart';
import 'meta_providers.dart';
import 'meta_service.dart';
import 'meta_sources.dart';

/// Full-screen editor for a song's info. Saves to the database only.
class MetaEditorScreen extends ConsumerStatefulWidget {
  const MetaEditorScreen({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<MetaEditorScreen> createState() => _MetaEditorScreenState();
}

class _MetaEditorScreenState extends ConsumerState<MetaEditorScreen> {
  late final TextEditingController _title,
      _artist,
      _album,
      _genre,
      _year,
      _number;
  String? _coverUrl; // chosen online cover, downloaded on save
  List<MetaCandidate>? _results;
  bool _searching = false;
  bool _saving = false;
  String? _error;
  String? _titleError; // shown under the Title field
  late final List<String> _loaded; // field texts as the track had them

  List<String> get _texts => [
    _title.text,
    _artist.text,
    _album.text,
    _genre.text,
    _year.text,
    _number.text,
  ];

  /// True when the fields or the cover differ from the loaded track.
  bool get _dirty => _coverUrl != null || !listEquals(_texts, _loaded);

  @override
  void initState() {
    super.initState();
    final t = widget.track;
    String known(String v, String unknown) => v == unknown ? '' : v;
    _title = TextEditingController(text: t.title);
    _artist = TextEditingController(text: known(t.artist, Track.unknownArtist));
    _album = TextEditingController(text: known(t.album, Track.unknownAlbum));
    _genre = TextEditingController(text: known(t.genre, Track.unknownGenre));
    _year = TextEditingController(text: t.year?.toString() ?? '');
    _number = TextEditingController(text: t.trackNumber?.toString() ?? '');
    _loaded = _texts;
  }

  @override
  void dispose() {
    for (final c in [_title, _artist, _album, _genre, _year, _number]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _error = null;
    });
    final query = MetaQuery(
      title: _title.text.trim(),
      artist: _artist.text.trim().isEmpty ? null : _artist.text.trim(),
      duration: widget.track.duration > Duration.zero
          ? widget.track.duration
          : null,
    );
    try {
      final r = await ref.read(metadataClientProvider).search(query);
      if (!mounted) return;
      setState(() => _results = r);
    } on MetaUnavailableException {
      if (!mounted) return;
      setState(
        () => _error =
            "Couldn't reach the lookup services. Check your connection.",
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _apply(MetaCandidate c) {
    // Keep the previous values so "Undo" can put them back.
    final ctrls = [_title, _artist, _album, _genre, _year, _number];
    final prevTexts = _texts;
    final prevCover = _coverUrl;
    setState(() {
      _title.text = c.title;
      _artist.text = c.artist;
      if (c.album != null) _album.text = c.album!;
      if (c.genre != null) _genre.text = c.genre!;
      if (c.year != null) _year.text = '${c.year}';
      if (c.trackNumber != null) _number.text = '${c.trackNumber}';
      if (c.artworkUrl != null) _coverUrl = c.artworkUrl;
    });
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Online match filled in'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              if (!mounted) return;
              setState(() {
                for (var i = 0; i < ctrls.length; i++) {
                  ctrls[i].text = prevTexts[i];
                }
                _coverUrl = prevCover;
              });
            },
          ),
        ),
      );
  }

  /// Asks before leaving with unsaved edits.
  Future<void> _confirmDiscard() async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your edits to this song will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _titleError = 'The title can\'t be empty.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(metaServiceProvider)
          .saveEdit(
            widget.track,
            MetaEdit(
              title: _title.text,
              artist: _artist.text,
              album: _album.text,
              genre: _genre.text,
              year: _int(_year),
              trackNumber: _int(_number),
              coverUrl: _coverUrl,
            ),
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit song info'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      width: 96,
                      height: 96,
                      child: _coverUrl != null
                          ? Image.network(
                              _coverUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const CoverArt(size: 96),
                            )
                          : CoverArt(
                              path: widget.track.coverPath,
                              trackId: widget.track.id,
                              size: 96,
                            ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _searching ? null : _search,
                          icon: _searching
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.travel_explore_rounded),
                          label: const Text('Find info online'),
                        ),
                        if (_coverUrl != null)
                          TextButton(
                            onPressed: () => setState(() => _coverUrl = null),
                            child: const Text('Keep current cover'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              const SizedBox(height: 16),
              _field(_title, 'Title', error: _titleError),
              _field(_artist, 'Artist'),
              _field(_album, 'Album'),
              _field(_genre, 'Genre'),
              Row(
                children: [
                  Expanded(child: _field(_year, 'Year', number: true)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      _number,
                      'Track number',
                      number: true,
                      last: true,
                    ),
                  ),
                ],
              ),
              if (_results != null) ...[
                const SizedBox(height: 8),
                Text('Online matches', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                if (_results!.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nothing found. Try changing the title or artist.',
                    ),
                  ),
                for (final c in _results!)
                  _CandidateTile(c, onTap: () => _apply(c)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController c,
    String label, {
    bool number = false,
    bool last = false,
    String? error,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      // The last field gets "Done": nothing follows it to move to.
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onChanged: (_) => setState(() {
        if (identical(c, _title)) _titleError = null;
      }),
      decoration: formFieldDecoration(context, label: label, error: error),
    ),
  );
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile(this.c, {required this.onTap});

  final MetaCandidate c;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final details = [
      c.artist,
      if (c.album != null) c.album!,
      if (c.year != null) '${c.year}',
    ].join(' · ');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 56,
          height: 56,
          child: c.artworkUrl == null
              ? const CoverArt(size: 56)
              : Image.network(
                  c.artworkUrl!,
                  fit: BoxFit.cover,
                  cacheWidth: 168,
                  errorBuilder: (_, _, _) => const CoverArt(size: 56),
                ),
        ),
      ),
      title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '$details\n${c.sources.map((s) => s.label).join(', ')}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
    );
  }
}
