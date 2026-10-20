import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics.dart';
import '../ui/theme/apple_style.dart';
import '../ui/theme/expressive_motion.dart';
import '../ui/theme/expressive_shapes.dart';
import '../ui/theme/oneui_style.dart';
import '../ui/widgets/glass/liquid_glass.dart';
import '../ui/widgets/oneui_dialog.dart';
import '../ui/widgets/player/on_art.dart';
import 'sponsored.dart';
import 'sponsored_providers.dart';

const _linksChannel = MethodChannel('com.amirhosin.tg_music/links');

/// Height a full card takes, and the least height it may be shown at.
const double kSponsoredCardHeight = 150;
const double kSponsoredMinHeight = 96;

/// The card may cover at most this share of the artwork's height. Below the
/// minimum the card is skipped for the song.
const double kSponsoredMaxOverlap = 0.35;

/// Touch target floor (DESIGN.md: 48 dp).
const double kTouchTarget = 48;

/// Opens a card's link. Network ads report the tap to the SDK, which opens
/// the advertiser's page itself. House cards open their url in the Telegram
/// app or the browser, through the same channel as message links.
Future<void> openSponsoredCard(SponsoredCard card) async {
  final report = card.reportClick;
  if (report != null) {
    try {
      await report();
    } catch (e) {
      Diagnostics.log('ads', 'click report failed: ${e.runtimeType}');
    }
    return;
  }
  try {
    await _linksChannel.invokeMethod<bool>('openUrl', {'url': card.url});
  } catch (e) {
    Diagnostics.log('ads', 'open link failed: ${e.runtimeType}');
  }
}

/// The card itself: a small label and sponsor, title, up to two lines of
/// text, an optional thumbnail and one button. Presentational only.
class SponsoredCardView extends StatelessWidget {
  const SponsoredCardView({
    super.key,
    required this.card,
    required this.onOpen,
    required this.onHide,
    required this.onWhy,
    this.dense = false,
  });

  final SponsoredCard card;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onWhy;

  /// Compact form for a short artwork area: one line of text, no thumbnail.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = PlayerInk.of(context);
    final apple = context.isApple;
    final oneUi = context.isOneUi;
    // Apple and One UI sit on the artwork: glass or a light tint. Material
    // uses the M3 container colour.

    final thumb = dense ? null : _thumb(context);
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: label and sponsor, then the button and the two actions.
          Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: card.badge.toUpperCase(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: ink.tertiary,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                      TextSpan(
                        text: '  ${card.sponsorName}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: ink.secondary,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Hide this card',
                // 15 px around an 18 px glyph: a 48 dp target.
                padding: const EdgeInsets.all(15),
                constraints: const BoxConstraints.tightFor(
                  width: kTouchTarget,
                  height: kTouchTarget,
                ),
                iconSize: 18,
                color: ink.secondary,
                icon: const Icon(Icons.close_rounded),
                onPressed: onHide,
              ),
              SizedBox.fromSize(
                size: const Size(kTouchTarget, kTouchTarget),
                child: PopupMenuButton<String>(
                  tooltip: 'More',
                  // 15 px around an 18 px glyph: a 48 dp target.
                  padding: const EdgeInsets.all(15),
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 18,
                    color: ink.secondary,
                  ),
                  onSelected: (_) => onWhy(),
                  itemBuilder: (_) => const [
                    PopupMenuItem<String>(
                      value: 'why',
                      child: Text('Why am I seeing this?'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (thumb != null) ...[thumb, const SizedBox(width: 10)],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: ink.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (card.text.isNotEmpty)
                      Text(
                        card.text,
                        maxLines: dense ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ink.secondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          // Its own row, so a long label never squeezes the sponsor name.
          Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: FilledButton.tonal(
              onPressed: onOpen,
              style: FilledButton.styleFrom(
                // Padded tap target (48 dp) around a 40 dp button.
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Text(
                card.buttonLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );

    final Widget surface;
    if (apple) {
      surface = LiquidGlass(
        onArt: true,
        blur: 16,
        shadow: false,
        radius: BorderRadius.circular(AppleTokens.cellRadius + 4),
        child: Material(type: MaterialType.transparency, child: body),
      );
    } else if (oneUi) {
      surface = Material(
        color: Colors.white.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.lg),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      );
    } else {
      surface = Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corners.l),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      );
    }
    return Semantics(
      container: true,
      label: '${card.badge}: ${card.title}. ${card.text}',
      child: surface,
    );
  }

  /// 44 px thumbnail. Null when there is no image. A failed download hides
  /// the image and keeps the text.
  Widget? _thumb(BuildContext context) {
    final bytes = card.imageBytes;
    final url = card.imageUrl;
    if (bytes == null && url == null) return null;
    final Widget image = bytes != null
        ? Image.memory(
            bytes,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : Image.network(
            url!,
            width: 44,
            height: 44,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            loadingBuilder: (ctx, child, progress) =>
                progress == null ? child : _placeholder(ctx),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    return ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
  }

  Widget _placeholder(BuildContext context) => Container(
    width: 44,
    height: 44,
    color: Colors.white.withValues(alpha: 0.12),
  );
}

/// Now Playing's sponsored slot. It takes no space when there is no card.
/// It is laid over the bottom of the artwork area (see Now Playing), so the
/// title and controls never move. A card is shown only when the picker chose
/// it for this song and the artwork area has room; it fades and grows in once.
class SponsoredSlot extends ConsumerStatefulWidget {
  const SponsoredSlot({super.key, required this.trackId});

  final String trackId;

  @override
  ConsumerState<SponsoredSlot> createState() => _SponsoredSlotState();
}

class _SponsoredSlotState extends ConsumerState<SponsoredSlot> {
  final Map<String, Future<SponsoredCard?>> _networkAds = {};

  @override
  Widget build(BuildContext context) {
    final pool = ref.watch(sponsoredPoolProvider);
    final decided = pool.isEmpty
        ? null
        : ref.read(sponsoredPickerProvider).decide(widget.trackId, pool);
    if (decided == null) return const SizedBox.shrink();
    if (decided.isNetworkMarker) {
      return FutureBuilder<SponsoredCard?>(
        future: _networkAds.putIfAbsent(
          widget.trackId,
          () => ref.read(sponsoredNetworkProvider).requestCard(),
        ),
        builder: (ctx, snap) {
          final ad = snap.data;
          if (snap.connectionState != ConnectionState.done || ad == null) {
            return const SizedBox.shrink();
          }
          return _appear(ad);
        },
      );
    }
    return _appear(decided);
  }

  /// Fades in and grows from the bottom, once per song. Skipped when there is
  /// no room for it.
  Widget _appear(SponsoredCard card) {
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedHeight || !box.hasBoundedWidth) {
          return const SizedBox.shrink();
        }
        // The square artwork is the top of this area. The card may cover at
        // most a third of it, and is skipped when even the compact form
        // would not fit in that.
        final artSide = math.min(box.maxWidth, box.maxHeight);
        final budget = artSide * kSponsoredMaxOverlap;
        if (budget < kSponsoredMinHeight) return const SizedBox.shrink();
        final large = MediaQuery.textScalerOf(context).scale(1) > 1.15;
        final dense = large || budget < kSponsoredCardHeight;
        // Drawn now: only now does the card use up the gap and the day's cap.
        ref.read(sponsoredPickerProvider).markShown(widget.trackId);
        final reduce = reduceMotion(context);
        return TweenAnimationBuilder<double>(
          key: ValueKey('appear-${widget.trackId}-${card.id}'),
          tween: Tween(begin: 0, end: 1),
          duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (ctx, t, child) => Opacity(
            opacity: t,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: t,
              child: child,
            ),
          ),
          // FittedBox only ever shrinks: a card taller than its share of the
          // artwork is scaled into it, never allowed to overflow.
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: budget),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: box.maxWidth,
                child: SponsoredCardView(
                  card: card,
                  dense: dense,
                  onOpen: () => openSponsoredCard(card),
                  onHide: _hide,
                  onWhy: () => _showWhy(card),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _hide() {
    ref.read(sponsoredPickerProvider).hide(widget.trackId);
    setState(() {});
  }

  Future<void> _showWhy(SponsoredCard card) {
    return showAppDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Why am I seeing this?'),
        content: Text(whyText(card)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}

/// The "Why am I seeing this?" text for [card], by where it came from.
String whyText(SponsoredCard card) {
  final source = card.kind == SponsoredKind.house
      ? 'This sponsor card is sold directly by the developer to support the '
            'app. Cards are picked at random, a few songs apart. No personal '
            'data is used to choose it.'
      : 'This ad comes from the Adivery ad network. The network may use '
            'device data to show ads, as its privacy policy describes.';
  return '$source\n\nDonating removes all ads. Hide a card with x, or see '
      'Settings to support the app.';
}
