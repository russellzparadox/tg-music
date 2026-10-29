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

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.track,
    required this.lyricLines,
    required this.service,
  });

  final Track track;
  final List<String> lyricLines;
  final ShareService service;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  ShareTab _tab = ShareTab.image;
  ShareCardFormat _format = ShareCardFormat.story;
  bool _busy = false;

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
      );
      if (!mounted) return;
      final opened = await widget.service.shareFile(
        path: file.path,
        mimeType: 'image/png',
        text: shareCaption(_track),
        preferTelegram: true,
      );
      if (!opened) _notify("Couldn't open the share sheet");
    } catch (e) {
      _notify(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _imagePane(double previewHeight) {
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
                  ),
                ),
              ),
            ),
          ),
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
    return ClipTab(track: track, lyricLines: widget.lyricLines);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final previewHeight = (media.height * 0.42).clamp(220.0, 420.0);
    final showImage = _tab == ShareTab.image;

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
          Offstage(offstage: !showImage, child: _imagePane(previewHeight)),
          Offstage(offstage: showImage, child: _clipPane()),
        ],
      ),
    );
  }
}
