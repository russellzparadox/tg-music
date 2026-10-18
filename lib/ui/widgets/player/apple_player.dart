import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';
import '../../theme/expressive_motion.dart';
import '../../util/format.dart';
import '../expressive_play_button.dart';
import '../wavy_seek_bar.dart';
import 'on_art.dart';

export 'on_art.dart';

Duration _anim(BuildContext context, int ms) =>
    reduceMotion(context) ? Duration.zero : Duration(milliseconds: ms);

/// The 36x5 pill at the top of a sheet-like page; tapping it closes the page.
class AppleGrabber extends StatelessWidget {
  const AppleGrabber({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: 'Close',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 24,
          width: 96,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: OnArt.tertiary,
                borderRadius: BorderRadius.circular(3),
              ),
              child: const SizedBox(width: 36, height: 5),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain glyph button that shrinks a little while pressed, with no circle or
/// ripple, like the transport glyphs in Apple Music.
class AppleGlyphButton extends StatefulWidget {
  const AppleGlyphButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 28,
    this.color = OnArt.primary,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final Color color;

  /// Draws the translucent rounded backdrop (an "on" state, like the lyrics or
  /// queue button when active).
  final bool selected;

  @override
  State<AppleGlyphButton> createState() => _AppleGlyphButtonState();
}

class _AppleGlyphButtonState extends State<AppleGlyphButton> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final box = (widget.size + 20).clamp(48.0, 96.0);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      selected: widget.selected,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => _set(true) : null,
          onTapUp: enabled ? (_) => _set(false) : null,
          onTapCancel: () => _set(false),
          onTap: widget.onPressed,
          child: AnimatedScale(
            scale: _down ? 0.88 : 1,
            duration: _anim(context, 120),
            curve: Curves.easeOut,
            child: SizedBox(
              width: box,
              height: 48,
              child: Center(
                child: AnimatedContainer(
                  duration: _anim(context, 200),
                  width: widget.size + 16,
                  height: widget.size + 12,
                  decoration: BoxDecoration(
                    color: widget.selected ? OnArt.fill : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    widget.icon,
                    size: widget.size,
                    color: enabled
                        ? widget.color
                        : widget.color.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A 34 dp translucent circle with an icon (favourite, ellipsis, lyrics
/// header actions).
class AppleCircleButton extends StatelessWidget {
  const AppleCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 34,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  /// Filled white circle with a dark glyph, for an "on" state.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: tooltip,
      selected: selected,
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          // 48 dp tap target around the visible circle.
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: AnimatedContainer(
                duration: _anim(context, 200),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? OnArt.primary : OnArt.fill,
                ),
                child: Icon(
                  icon,
                  size: size * 0.6,
                  color: selected ? const Color(0xFF000000) : OnArt.primary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Previous, play/pause and next as large plain glyphs without circles.
class AppleTransport extends StatelessWidget {
  const AppleTransport({
    super.key,
    required this.playing,
    required this.loading,
    required this.onPrevious,
    required this.onPlayPause,
    required this.onNext,
    this.playSize = 72,
    this.skipSize = 44,
  });

  final bool playing;
  final bool loading;
  final VoidCallback? onPrevious;
  final VoidCallback onPlayPause;
  final VoidCallback? onNext;
  final double playSize;
  final double skipSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        AppleGlyphButton(
          icon: Icons.fast_rewind_rounded,
          tooltip: 'Previous',
          size: skipSize,
          onPressed: onPrevious,
        ),
        ExpressivePlayButton(
          size: playSize,
          playing: playing,
          loading: loading,
          color: OnArt.primary,
          onPressed: onPlayPause,
        ),
        AppleGlyphButton(
          icon: Icons.fast_forward_rounded,
          tooltip: 'Next',
          size: skipSize,
          onPressed: onNext,
        ),
      ],
    );
  }
}

/// Thin capsule scrubber with elapsed / remaining times under its ends and an
/// optional [center] label (AutoMix, quality badge) between them.
class AppleScrubber extends StatelessWidget {
  const AppleScrubber({
    super.key,
    required this.position,
    required this.total,
    required this.playing,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onSeekBy,
    this.center,
  });

  /// Current position in ms (the drag position while dragging).
  final double position;
  final Duration total;
  final bool playing;

  /// Null when the length is unknown (not seekable).
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  /// Accessibility increase / decrease step.
  final ValueChanged<Duration>? onSeekBy;
  final Widget? center;

  static const Duration _step = Duration(seconds: 10);

  @override
  Widget build(BuildContext context) {
    final totalMs = total.inMilliseconds;
    final max = totalMs > 0 ? totalMs.toDouble() : 1.0;
    final pos = position.clamp(0.0, max);
    final remaining = Duration(milliseconds: (max - pos).round());
    String label(double ms) =>
        formatDuration(Duration(milliseconds: ms.round()));
    final timeStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: OnArt.secondary,
      fontSize: 12,
      fontWeight: FontWeight.w600,
      fontFeatures: tabularFigures,
    );
    final seekable = totalMs > 0 && onSeekBy != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        WavySeekBar(
          value: pos,
          max: max,
          playing: playing,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
          semanticValue: '${label(pos)} of ${formatDuration(total)}',
          semanticIncreasedValue:
              '${label((pos + _step.inMilliseconds).clamp(0.0, max))} of ${formatDuration(total)}',
          semanticDecreasedValue:
              '${label((pos - _step.inMilliseconds).clamp(0.0, max))} of ${formatDuration(total)}',
          onIncrease: seekable ? () => onSeekBy!(_step) : null,
          onDecrease: seekable ? () => onSeekBy!(-_step) : null,
        ),
        SizedBox(
          height: 24,
          child: Row(
            children: [
              SizedBox(width: 56, child: Text(label(pos), style: timeStyle)),
              Expanded(child: Center(child: center)),
              SizedBox(
                width: 56,
                child: Text(
                  totalMs > 0 ? '-${formatDuration(remaining)}' : '',
                  textAlign: TextAlign.end,
                  style: timeStyle,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Small centered label under the scrubber: "AutoMix" while two songs overlap,
/// else a quiet format badge.
class AppleScrubberLabel extends StatelessWidget {
  const AppleScrubberLabel({super.key, required this.mixing, this.format});

  final bool mixing;

  /// File format such as "MP3"; null shows nothing when not mixing.
  final String? format;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: OnArt.secondary,
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
    Widget? child;
    if (mixing) {
      child = Semantics(
        liveRegion: true,
        label: 'AutoMix is blending into the next song',
        excludeSemantics: true,
        child: DecoratedBox(
          key: const ValueKey('automix-chip'),
          decoration: BoxDecoration(
            color: OnArt.fill,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 11,
                  color: OnArt.secondary,
                ),
                const SizedBox(width: 4),
                Text('AutoMix', style: style),
              ],
            ),
          ),
        ),
      );
    } else if (format != null && format!.isNotEmpty) {
      child = DecoratedBox(
        key: const ValueKey('quality-badge'),
        decoration: BoxDecoration(
          border: Border.all(color: OnArt.tertiary, width: 0.75),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: Text(format!, style: style),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: _anim(context, 250),
      child: child ?? const SizedBox.shrink(key: ValueKey('no-label')),
    );
  }
}

/// "MP3" / "FLAC" from a file name, or null when it has no sensible extension.
String? formatBadge(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return null;
  final ext = fileName.substring(dot + 1);
  if (ext.length > 5) return null;
  return ext.toUpperCase();
}

/// Blurred, dark translucent surface with rounded top corners for sheets that
/// open over the player (queue): the art-tinted page shows through, blurred.
class AppleSheetSurface extends StatelessWidget {
  const AppleSheetSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppleTokens.sheetRadius),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
        child: ColoredBox(
          color: AppleTokens.dark.barMaterial.withValues(alpha: 0.72),
          child: child,
        ),
      ),
    );
  }
}

/// One inset-grouped row group: rounded cells with hairline separators, as in
/// the Apple sheets (sleep timer, transitions).
class AppleGroup extends StatelessWidget {
  const AppleGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.apple;
    if (t == null) return Column(children: children);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppleTokens.cellRadius),
      child: ColoredBox(
        color: t.groupedCell,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: t.separator,
                  ),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// A row in an [AppleGroup]: title, optional subtitle, accent check when
/// [selected].
class AppleCheckRow extends StatelessWidget {
  const AppleCheckRow({
    super.key,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.selected = false,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.apple!;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: tt.bodyLarge),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: tt.bodySmall?.copyWith(
                            color: t.secondaryLabel,
                          ),
                        ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(Icons.check_rounded, size: 22, color: t.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
