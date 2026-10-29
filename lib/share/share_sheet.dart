import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../ui/theme/apple_style.dart';
import '../ui/util/errors.dart';
import '../ui/widgets/apple_list.dart';
import '../ui/widgets/glass/glass_sheet.dart';
import '../ui/widgets/youtube/yt_track_actions.dart' show ytShareLink;
import '../ui/widgets/sheet_dismiss.dart';
import 'clip_tab.dart';
import 'share_card.dart';
import 'share_service.dart';
import 'share_style.dart';

/// The two tabs of the share sheet.
enum ShareTab {
  image('Image'),
  clip('Clip');

  const ShareTab(this.label);
  final String label;
}

/// Text sent with the shared file: "Title - Artist", the YouTube Music link
/// of a YouTube song, and the app link.
String shareCaption(Track track) {
  final title = track.title.trim();
  final artist = track.artist.trim();
  final head = [
    if (title.isNotEmpty) title,
    if (artist.isNotEmpty) artist,
  ].join(' - ');
  return [
    if (head.isNotEmpty) head,
    if (track.isYoutube) ytShareLink(track.youtubeVideoId),
    appShareUrl,
  ].join('\n');
}

/// Opens the share sheet for [track]: a preview of the share card, the
/// Story / Square toggle, and a Share button. [lyricLines] are shown on the
/// card (the "Share lyrics" action passes the selected lines).
Future<void> showShareSheet(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  List<String> lyricLines = const [],
}) {
  final service = ref.read(shareServiceProvider);
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: !context.isApple,
    backgroundColor: GlassSheetSurface.backgroundFor(context),
    builder: (_) => GlassSheetSurface(
      child: _ShareSheet(
        track: track,
        lyricLines: lyricLines,
        service: service,
      ),
    ),
  );
}

class _ShareSheet extends ConsumerStatefulWidget {
  const _ShareSheet({
    required this.track,
    required this.lyricLines,
    required this.service,
  });

  final Track track;
  final List<String> lyricLines;
  final ShareService service;

  @override
  ConsumerState<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends ConsumerState<_ShareSheet> {
  ShareTab _tab = ShareTab.image;
  ShareCardFormat _format = ShareCardFormat.story;
  late ShareStyle _style;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _style = ref.read(lastShareStyleProvider);
  }

  void _chooseStyle(ShareStyle style) {
    setState(() => _style = style);
    ref.read(lastShareStyleProvider.notifier).choose(style);
  }

  /// The track after a download from the Clip tab; the widget's track before.
  Track? _downloaded;

  Track get _track => _downloaded ?? widget.track;

  void _notify(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(text)),
    );
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final dir = await widget.service.shareDirectory();
      if (!mounted) return;
      final File file = await renderShareCard(
        context: context,
        track: _track,
        format: _format,
        directory: dir,
        lyricLines: widget.lyricLines,
        style: _style,
      );
      if (!mounted) return;
      final opened = await widget.service.shareFile(
        path: file.path,
        mimeType: 'image/png',
        text: shareCaption(_track),
        preferTelegram: false,
      );
      if (!opened) _notify("Couldn't open the share sheet");
    } catch (e) {
      _notify(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _imagePane(double previewHeight, Color? dominant) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: previewHeight,
          child: Center(
            child: AspectRatio(
              aspectRatio: _format.aspect,
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: _format.width,
                  height: _format.height,
                  child: ShareCard(
                    track: _track,
                    format: _format,
                    lyricLines: widget.lyricLines,
                    style: _style,
                    dominant: dominant,
                  ),
                ),
              ),
            ),
          ),
        ),
        _StylePicker(
          selected: _style,
          cover: shareCoverProvider(_track),
          dominant: dominant,
          onChanged: _chooseStyle,
        ),
        const SizedBox(height: 16),
        AppleSegmented<ShareCardFormat>(
          value: _format,
          options: [for (final f in ShareCardFormat.values) (f, f.label)],
          onChanged: (f) => setState(() => _format = f),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _share,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.ios_share_rounded),
          label: const Text('Share'),
        ),
      ],
    );
  }

  /// The Clip tab: the clip controls for a downloaded song, else the
  /// download prompt. Both tabs stay mounted (see [build]), so a clip that is
  /// being made survives a switch to the Image tab.
  Widget _clipPane() {
    final track = _track;
    if (!track.isDownloaded) {
      return ClipNeedsDownload(
        track: track,
        onDownloaded: (t) => setState(() => _downloaded = t),
      );
    }
    return ClipTab(track: track, lyricLines: widget.lyricLines, style: _style);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final previewHeight = (media.height * 0.42).clamp(220.0, 420.0);
    final showImage = _tab == ShareTab.image;
    final dominant = ref
        .watch(shareDominantProvider(shareCoverKeyOf(_track)))
        .value;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppleSegmented<ShareTab>(
            value: _tab,
            options: [for (final t in ShareTab.values) (t, t.label)],
            onChanged: (t) => setState(() => _tab = t),
          ),
          const SizedBox(height: 16),
          Offstage(
            offstage: !showImage,
            child: _imagePane(previewHeight, dominant),
          ),
          Offstage(offstage: showImage, child: _clipPane()),
        ],
      ),
    );
  }
}

/// The row of card styles: a small thumbnail of each, labelled, in a
/// horizontal list. The selected one gets the accent ring.
class _StylePicker extends StatelessWidget {
  const _StylePicker({
    required this.selected,
    required this.cover,
    required this.dominant,
    required this.onChanged,
  });

  final ShareStyle selected;
  final ImageProvider? cover;
  final Color? dominant;
  final ValueChanged<ShareStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.layoutTokens;
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: ShareStyle.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final style = ShareStyle.values[i];
          final on = style == selected;
          return Semantics(
            button: true,
            selected: on,
            label: '${style.label} style',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(style),
              child: SizedBox(
                width: 72,
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: on ? t.accent : t.separator,
                          width: on ? 2.5 : 1,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ShareStyleBackground(
                              style: style,
                              cover: cover,
                              dominant: dominant,
                            ),
                            Center(
                              child: Text(
                                'Aa',
                                style: TextStyle(
                                  color: style.textColor(dominant),
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      style.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                        color: on ? t.label : t.secondaryLabel,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
