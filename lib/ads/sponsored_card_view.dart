import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/diagnostics.dart';
import '../support/support_screen.dart';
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

/// Height a full card takes, and the least height the compact card may be
/// shown at: one 48 dp row with 12 dp above and below.
const double kSponsoredCardHeight = 150;
const double kSponsoredCompactHeight = 72;

/// The card may cover at most this share of the artwork's height. Below the
/// minimum the card is skipped for the song.
const double kSponsoredMaxOverlap = 0.35;

/// Touch target floor (DESIGN.md: 48 dp).
const double kTouchTarget = 48;

/// Opens the Support screen, where donating or entering a supporter code
/// removes all ads.
void openSupportFromAds(BuildContext context) {
  Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SupportScreen()));
}

/// The text direction of [text], from its first letter: right-to-left for
/// Arabic, Hebrew and related scripts, left-to-right for Latin letters.
/// Falls back to [fallback] when the text has no letters.
TextDirection _dirOf(String text, TextDirection fallback) {
  for (final r in text.runes) {
    if ((r >= 0x0590 && r <= 0x08FF) ||
        (r >= 0xFB1D && r <= 0xFDFF) ||
        (r >= 0xFE70 && r <= 0xFEFF)) {
      return TextDirection.rtl;
    }
    if ((r >= 0x41 && r <= 0x5A) ||
        (r >= 0x61 && r <= 0x7A) ||
        (r >= 0xC0 && r <= 0x24F)) {
      return TextDirection.ltr;
    }
  }
  return fallback;
}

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

/// The card itself. Full form: a small label and sponsor, title, up to two
/// lines of text, an optional thumbnail and one button, with hide and more.
/// Compact form, for a short artwork area: one 48 dp row with a small image
/// or icon, the title on one line, the button and more. Its body text is
/// dropped, and hide moves into the more menu. Presentational only.
class SponsoredCardView extends StatelessWidget {
  const SponsoredCardView({
    super.key,
    required this.card,
    required this.onOpen,
    required this.onHide,
    required this.onWhy,
    this.compact = false,
  });

  final SponsoredCard card;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onWhy;

  /// Compact form for a short artwork area (see the class comment).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = PlayerInk.of(context);
    final apple = context.isApple;
    final oneUi = context.isOneUi;
    // Apple and One UI sit on the artwork: glass or a light tint. Material
    // uses the M3 container colour.

    final thumb = compact ? null : _thumb(context);
    final ambient = Directionality.of(context);
    final textDir = _dirOf(card.title, ambient);
    final body = compact
        ? _compactBody(context, textDir)
        : Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 6),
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
              _moreMenu(context, ink),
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
                    Directionality(
                      textDirection: textDir,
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
                              maxLines: 2,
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
              ),
            ],
          ),
          const SizedBox(height: 2),
          // Its own row, so a long label never squeezes the sponsor name.
          Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: _cta(),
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

  /// Compact row: [image or icon] [title and label] [button] [more], 12 dp
  /// above and below a 48 dp row, so the card is [kSponsoredCompactHeight]
  /// tall. The button is a 48 dp icon whose tooltip is the button text.
  Widget _compactBody(BuildContext context, TextDirection textDir) {
    final theme = Theme.of(context);
    final ink = PlayerInk.of(context);
    // The label goes under the title only while both lines fit in 48 dp.
    final showLabel = MediaQuery.textScalerOf(context).scale(1) <= 1.15;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 0, 12),
      child: Row(
        children: [
          _thumb(context, size: 32) ?? _iconTile(ink),
          const SizedBox(width: 8),
          Expanded(
            child: Directionality(
              textDirection: textDir,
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
                  if (showLabel)
                    Text(
                      card.badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: ink.secondary),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          _compactCta(context),
          _moreMenu(context, ink),
        ],
      ),
    );
  }

  /// The compact button: a 48 dp tonal icon. Its tooltip, which is also its
  /// semantics label, is the button text. Tapping does what [_cta] does.
  Widget _compactCta(BuildContext context) => Semantics(
    container: true,
    label: card.buttonLabel,
    child: IconButton.filledTonal(
      tooltip: card.buttonLabel,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: kTouchTarget,
        height: kTouchTarget,
      ),
      iconSize: 22,
      icon: Icon(
        context.isApple
            ? Icons.arrow_forward_rounded
            : Icons.open_in_new_rounded,
      ),
      onPressed: onOpen,
    ),
  );

  /// The card's one button, in full form. A 40 dp button inside a 48 dp tap
  /// target.
  Widget _cta() => FilledButton.tonal(
    onPressed: onOpen,
    style: FilledButton.styleFrom(
      // Padded tap target (48 dp) around a 40 dp button.
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    child: Text(card.buttonLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  /// The overflow menu, a 48 dp target. Compact form adds hide, which has no
  /// close button of its own there.
  Widget _moreMenu(BuildContext context, PlayerInk ink) {
    return SizedBox.fromSize(
      size: const Size(kTouchTarget, kTouchTarget),
      child: PopupMenuButton<String>(
        tooltip: 'More',
        // 15 px around an 18 px glyph: a 48 dp target.
        padding: const EdgeInsets.all(15),
        icon: Icon(Icons.more_horiz_rounded, size: 18, color: ink.secondary),
        onSelected: (value) {
          if (value == 'remove') {
            openSupportFromAds(context);
          } else if (value == 'hide') {
            onHide();
          } else {
            onWhy();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem<String>(
            value: 'why',
            child: Text('Why am I seeing this?'),
          ),
          const PopupMenuItem<String>(
            value: 'remove',
            child: Text('Remove ads'),
          ),
          if (compact)
            const PopupMenuItem<String>(
              value: 'hide',
              child: Text('Hide this card'),
            ),
        ],
      ),
    );
  }

  /// Stands in for the thumbnail in compact form when the card has no image.
  Widget _iconTile(PlayerInk ink) => Container(
    width: 32,
    height: 32,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(Icons.campaign_rounded, size: 18, color: ink.secondary),
  );

  /// Square thumbnail, 44 px in full form and 32 px in compact form. Null
  /// when there is no image. A failed download hides the image and keeps the
  /// text.
  Widget? _thumb(BuildContext context, {double size = 44}) {
    final bytes = card.imageBytes;
    final url = card.imageUrl;
    if (bytes == null && url == null) return null;
    final Widget image = bytes != null
        ? Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          )
        : Image.network(
            url!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            loadingBuilder: (ctx, child, progress) =>
                progress == null ? child : _placeholder(size),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    return ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
  }

  Widget _placeholder(double size) => Container(
    width: size,
    height: size,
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
        // most a third of it: the full card when that fits, else the compact
        // one. It is skipped only when even the compact form does not fit.
        final artSide = math.min(box.maxWidth, box.maxHeight);
        final budget = artSide * kSponsoredMaxOverlap;
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        // Large system text always gets the compact form.
        final full = textScale <= 1.15 && budget >= kSponsoredCardHeight;
        // Skipped rather than scaled: a scaled card would shrink its 48 dp
        // buttons below the touch floor. Text grows with the system scale.
        final compactNeeded = kSponsoredCompactHeight * math.max(1.0, textScale);
        if (!full && budget < compactNeeded) return const SizedBox.shrink();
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
          child: SizedBox(
            width: box.maxWidth,
            child: SponsoredCardView(
              card: card,
              compact: !full,
              onOpen: () => openSponsoredCard(card),
              onHide: _hide,
              onWhy: () => _showWhy(card),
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
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              if (mounted) openSupportFromAds(context);
            },
            child: const Text('Remove ads'),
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
  return '$source\n\nDonating or entering a supporter code removes all ads.';
}
