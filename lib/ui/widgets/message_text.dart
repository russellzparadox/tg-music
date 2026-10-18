import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../state/caption_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_shapes.dart';
import 'glass/liquid_glass.dart';
import 'player/apple_player.dart';
import 'sheet_dismiss.dart';

const _linksChannel = MethodChannel('com.amirhosin.tg_music/links');

/// The text posted with [track]'s Telegram message: the stored caption when
/// the track has one, otherwise the fetched value. Null while loading or when
/// it could not be read; '' when the message has no text.
String? watchMessageText(WidgetRef ref, Track track) =>
    track.caption ?? ref.watch(trackCaptionProvider(track)).value;

/// Quiet card with the song's message text. Collapsed by default to a
/// one-line preview; tapping the header expands the full, selectable text
/// (links open on tap) and tapping it again collapses it. Shows nothing while
/// loading, when the text is unknown, or when there is none.
class MessageTextCard extends ConsumerStatefulWidget {
  const MessageTextCard({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<MessageTextCard> createState() => _MessageTextCardState();
}

class _MessageTextCardState extends ConsumerState<MessageTextCard> {
  bool _expanded = false;

  @override
  void didUpdateWidget(MessageTextCard old) {
    super.didUpdateWidget(old);
    // A different song starts collapsed again.
    if (old.track.id != widget.track.id) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final text = watchMessageText(ref, widget.track)?.trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Apple style: it sits on the art-tinted Now Playing background, so it is
    // a translucent white card with white text.
    final apple = context.isApple;
    final muted = apple ? OnArt.secondary : scheme.onSurfaceVariant;
    final header = InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.chat_bubble_outline_rounded, size: 20, color: muted),
            const SizedBox(width: 12),
            Expanded(
              child: ExcludeSemantics(
                child: Text(
                  _expanded ? 'Message' : text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 20,
              color: muted,
            ),
          ],
        ),
      ),
    );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (_expanded)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.25,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _LinkifiedText(text: text),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        label: 'Message text',
        expanded: _expanded,
        child: apple
            // A Liquid Glass card over the art background.
            ? LiquidGlass(
                onArt: true,
                blur: 16,
                shadow: false,
                radius: BorderRadius.circular(AppleTokens.cellRadius + 4),
                child: Material(
                  type: MaterialType.transparency,
                  child: content,
                ),
              )
            : Material(
                color: scheme.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(Corners.l),
                ),
                clipBehavior: Clip.antiAlias,
                child: content,
              ),
      ),
    );
  }
}

/// Bottom sheet with the full message text of [track]; selectable, with links
/// that open in the Telegram app or browser.
Future<void> showMessageTextSheet(BuildContext context, Track track) {
  return showAppSheet<void>(
    context: context,
    showDragHandle: !context.isApple,
    useSafeArea: true,
    isScrollControlled: true,
    // Apple style: a Liquid Glass panel over the art background.
    backgroundColor: context.isApple ? Colors.transparent : null,
    builder: (ctx) => ctx.isApple
        ? AppleGlassSheet(child: _MessageTextSheet(track: track))
        : _MessageTextSheet(track: track),
  );
}

class _MessageTextSheet extends ConsumerWidget {
  const _MessageTextSheet({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = watchMessageText(ref, track)?.trim();
    final loading =
        track.caption == null &&
        ref.watch(trackCaptionProvider(track)).isLoading;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Message',
              style: context.isApple
                  ? theme.textTheme.titleLarge
                  : theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (text == null)
              Text(
                "Couldn't load the message text",
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else if (text.isEmpty)
              Text(
                'No message text',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              )
            else
              _LinkifiedText(text: text),
          ],
        ),
      ),
    );
  }
}

final _urlPattern = RegExp(r'(https?://|tg://)[^\s<>]+', caseSensitive: false);

/// Selectable text whose http(s) and tg:// links open on tap.
class _LinkifiedText extends StatefulWidget {
  const _LinkifiedText({required this.text});

  final String text;

  @override
  State<_LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<_LinkifiedText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _open(String url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var ok = false;
    try {
      ok =
          await _linksChannel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } catch (_) {}
    if (!ok) {
      messenger?.showSnackBar(
        const SnackBar(content: Text("Couldn't open link")),
      );
    }
  }

  List<InlineSpan> _spans(TextStyle linkStyle) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _urlPattern.allMatches(widget.text)) {
      // Trailing punctuation belongs to the sentence, not the link.
      var url = m.group(0)!;
      url = url.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
      if (m.start > last) {
        spans.add(TextSpan(text: widget.text.substring(last, m.start)));
      }
      final recognizer = TapGestureRecognizer()..onTap = () => _open(url);
      _recognizers.add(recognizer);
      spans.add(TextSpan(text: url, style: linkStyle, recognizer: recognizer));
      last = m.start + url.length;
    }
    if (last < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(last)));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SelectableText.rich(
      TextSpan(
        style: theme.textTheme.bodyLarge,
        children: _spans(
          TextStyle(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
