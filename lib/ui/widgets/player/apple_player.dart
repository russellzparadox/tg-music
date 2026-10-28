import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/apple_style.dart';
import '../../theme/expressive_motion.dart';
import '../../theme/expressive_shapes.dart' show groupedRadius;
import '../../theme/oneui_style.dart';
import '../../util/format.dart';
import '../expressive_play_button.dart';
import '../glass/liquid_glass.dart';
import '../wavy_seek_bar.dart';
import 'beat_clock.dart';
import 'beat_effects.dart';
import 'motion.dart';
import 'on_art.dart';
import 'oneui_player.dart';

export 'motion.dart';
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
          // 48 dp tall to be a proper touch target; the pill stays 36x5.
          height: 48,
          width: 96,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: PlayerInk.of(context).tertiary,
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

/// Icon colour inside the round buttons of the player.
Color _discIcon(BuildContext context, bool selected) {
  if (context.isApple || context.isOneUi) return OnArt.primary;
  final scheme = Theme.of(context).colorScheme;
  return selected ? scheme.onSecondaryContainer : scheme.onSurface;
}

/// Tap target shared by the glass buttons: 48 dp hit area, springy shrink
/// while pressed, button semantics and a tooltip. [builder] gets the pressed
/// state.
class _Pressable extends StatefulWidget {
  const _Pressable({
    required this.tooltip,
    required this.onPressed,
    required this.selected,
    required this.builder,
    this.width = 48,
    this.height = 48,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double? width;
  final double height;
  final Widget Function(BuildContext context, bool down) builder;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      selected: widget.selected,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: Tooltip(
        message: widget.tooltip,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: enabled ? (_) => _set(true) : null,
          onPointerUp: (_) => _set(false),
          onPointerCancel: (_) => _set(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: SizedBox(
              width: widget.width,
              height: widget.height,
              child: Center(
                child: Opacity(
                  opacity: enabled ? 1 : 0.4,
                  child: SpringScale(
                    scale: _down ? 0.9 : 1,
                    stiffness: 520,
                    damping: 0.7,
                    child: widget.builder(context, _down),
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

/// A round Liquid Glass button over the art background. [selected] is the
/// "on" state: brighter, tinted glass.
class _GlassDisc extends StatelessWidget {
  const _GlassDisc({
    required this.size,
    required this.down,
    required this.selected,
    required this.child,
  });

  final double size;
  final bool down;
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.isOneUi) {
      // One UI: a solid translucent white disc (no glass blur).
      return AnimatedContainer(
        duration: _anim(context, 200),
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected || down ? OnArt.track : OnArt.fill,
        ),
        child: Center(child: child),
      );
    }
    if (!context.isApple) {
      // Material: a tonal circle, secondary container when on.
      final scheme = Theme.of(context).colorScheme;
      return AnimatedContainer(
        duration: _anim(context, 200),
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected
              ? scheme.secondaryContainer
              : down
              ? scheme.surfaceContainerHighest
              : scheme.surfaceContainerHigh,
        ),
        child: Center(child: child),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selected ? 1 : 0),
      duration: _anim(context, 260),
      curve: Curves.easeOutCubic,
      builder: (context, on, child) => LiquidGlass(
        onArt: true,
        blur: 14,
        shadow: false,
        pressed: down || selected,
        radius: BorderRadius.circular(size / 2),
        tint: Colors.white.withValues(alpha: 0.14 * on),
        child: SizedBox(width: size, height: size, child: child),
      ),
      child: Center(child: child),
    );
  }
}

/// A plain glyph button that shrinks a little while pressed. A soft glass
/// circle flashes behind it on touch, like the transport controls in iOS 26.
/// With [nudge] set the glyph also bounces that way on tap (Apple's
/// double-chevron forward bounce): 1 = forward, -1 = backward.
class AppleGlyphButton extends StatefulWidget {
  const AppleGlyphButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 28,
    this.color,
    this.selected = false,
    this.nudge = 0,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  /// Glyph colour; null = the player's primary ink.
  final Color? color;

  /// Draws a translucent rounded backdrop (an "on" state).
  final bool selected;

  /// Direction the glyph bounces on tap; 0 for none.
  final int nudge;

  @override
  State<AppleGlyphButton> createState() => _AppleGlyphButtonState();
}

class _AppleGlyphButtonState extends State<AppleGlyphButton>
    with SingleTickerProviderStateMixin {
  bool _down = false;

  late final AnimationController _nudge = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
  );

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  void _tap() {
    if (widget.nudge != 0 && !reduceMotion(context)) _nudge.forward(from: 0);
    widget.onPressed?.call();
  }

  @override
  void dispose() {
    _nudge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final ink = PlayerInk.of(context);
    final glyph = widget.color ?? ink.primary;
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
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: enabled ? (_) => _set(true) : null,
          onPointerUp: (_) => _set(false),
          onPointerCancel: (_) => _set(false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? _tap : null,
            child: SpringScale(
              scale: _down ? 0.86 : 1,
              stiffness: 520,
              damping: 0.7,
              child: SizedBox(
                width: box,
                height: 48,
                child: Center(
                  child: PressFlash(
                    down: _down,
                    size: math.min(box, widget.size + 22),
                    child: AnimatedContainer(
                      duration: _anim(context, 200),
                      width: widget.size + 16,
                      height: widget.size + 12,
                      decoration: BoxDecoration(
                        color: widget.selected ? ink.fill : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: AnimatedBuilder(
                        animation: _nudge,
                        builder: (context, child) {
                          final t = _nudge.value;
                          final dx =
                              widget.nudge *
                              11 *
                              math.sin(t * math.pi) *
                              (1 - 0.35 * t);
                          return Transform.translate(
                            offset: Offset(dx, 0),
                            child: child,
                          );
                        },
                        child: Icon(
                          widget.icon,
                          size: widget.size,
                          color: enabled
                              ? glyph
                              : glyph.withValues(alpha: 0.35),
                        ),
                      ),
                    ),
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

/// A 34 dp Liquid Glass circle with an icon (favourite, ellipsis, lyrics
/// header actions). The icon pops with a spring when it changes (star on /
/// off).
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

  /// "On" state: brighter glass.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      tooltip: tooltip,
      onPressed: onPressed,
      selected: selected,
      builder: (context, down) => _GlassDisc(
        size: size,
        down: down,
        selected: selected,
        child: AnimatedSwitcher(
          duration: _anim(context, 380),
          switchInCurve: Curves.elasticOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, a) => ScaleTransition(
            scale: a,
            child: FadeTransition(opacity: a, child: child),
          ),
          child: Icon(
            icon,
            key: ValueKey(icon),
            size: size * 0.6,
            color: _discIcon(context, selected),
          ),
        ),
      ),
    );
  }
}

/// A 44 dp Liquid Glass circle for the bottom row of Now Playing (lyrics,
/// transitions, sleep timer, tuning, queue). [selected] lights the glass up.
class AppleGlassButton extends StatelessWidget {
  const AppleGlassButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      tooltip: tooltip,
      onPressed: onPressed,
      selected: selected,
      builder: (context, down) => _GlassDisc(
        size: size,
        down: down,
        selected: selected,
        child: Icon(
          icon,
          size: size * 0.5,
          color: _discIcon(context, selected),
        ),
      ),
    );
  }
}

/// A Liquid Glass pill with arbitrary content (active sleep timer, queue
/// toggles). [selected] brightens it.
class AppleGlassPill extends StatelessWidget {
  const AppleGlassPill({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.child,
    this.selected = false,
    this.height = 44,
    this.width,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;
  final bool selected;
  final double height;

  /// Null shrink-wraps the content; `double.infinity` fills the parent.
  final double? width;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return _Pressable(
      tooltip: tooltip,
      onPressed: onPressed,
      selected: selected,
      width: width,
      height: math.max(48, height),
      builder: (context, down) => context.isOneUi
          // One UI: a solid translucent white pill, brighter when on.
          ? AnimatedContainer(
              duration: _anim(context, 200),
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height / 2),
                color: selected || down ? OnArt.track : OnArt.fill,
              ),
              child: Padding(
                padding: padding,
                child: Center(child: child),
              ),
            )
          : !context.isApple
          // Material: a tonal pill, secondary container when on.
          ? AnimatedContainer(
              duration: _anim(context, 200),
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(height / 2),
                color: selected
                    ? Theme.of(context).colorScheme.secondaryContainer
                    : down
                    ? Theme.of(context).colorScheme.surfaceContainerHighest
                    : Theme.of(context).colorScheme.surfaceContainerHigh,
              ),
              child: Padding(
                padding: padding,
                child: Center(child: child),
              ),
            )
          : TweenAnimationBuilder<double>(
              tween: Tween(end: selected ? 1 : 0),
              duration: _anim(context, 260),
              curve: Curves.easeOutCubic,
              builder: (context, on, child) => LiquidGlass(
                onArt: true,
                blur: 14,
                shadow: false,
                pressed: down || selected,
                tint: Colors.white.withValues(alpha: 0.14 * on),
                child: SizedBox(
                  height: height,
                  child: Padding(
                    padding: padding,
                    child: Center(child: child),
                  ),
                ),
              ),
              child: child,
            ),
    );
  }
}

/// Previous, play/pause and next as large plain glyphs without circles. The
/// skip glyphs bounce in their direction when tapped.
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
    if (context.isOneUi) {
      // One UI: plain glyphs either side of a 64 dp white play circle.
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          AppleGlyphButton(
            icon: Icons.fast_rewind_rounded,
            tooltip: 'Previous',
            size: skipSize,
            nudge: -1,
            onPressed: onPrevious,
          ),
          Builder(
            builder: (context) {
              final play = OneUiPlayButton(
                size: 64,
                playing: playing,
                loading: loading,
                onPressed: onPlayPause,
              );
              return BeatClock.isActive(context)
                  ? BeatRings(diameter: 64, child: play)
                  : play;
            },
          ),
          AppleGlyphButton(
            icon: Icons.fast_forward_rounded,
            tooltip: 'Next',
            size: skipSize,
            nudge: 1,
            onPressed: onNext,
          ),
        ],
      );
    }
    if (!context.isApple) {
      // Material: a connected button group, prev | play | next, 4 dp apart.
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _TransportButton(
            tooltip: 'Previous',
            icon: Icons.skip_previous_rounded,
            onPressed: onPrevious,
            radius: const BorderRadius.horizontal(
              left: Radius.circular(40),
              right: Radius.circular(12),
            ),
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (context) {
              final play = ExpressivePlayButton(
                size: 88,
                playing: playing,
                loading: loading,
                onPressed: onPlayPause,
              );
              return BeatClock.isActive(context)
                  ? BeatHalo(size: 88, child: play)
                  : play;
            },
          ),
          const SizedBox(width: 4),
          _TransportButton(
            tooltip: 'Next',
            icon: Icons.skip_next_rounded,
            onPressed: onNext,
            radius: const BorderRadius.horizontal(
              left: Radius.circular(12),
              right: Radius.circular(40),
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        AppleGlyphButton(
          icon: Icons.fast_rewind_rounded,
          tooltip: 'Previous',
          size: skipSize,
          nudge: -1,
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
          nudge: 1,
          onPressed: onNext,
        ),
      ],
    );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    required this.radius,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    return SizedBox(
      width: 56,
      height: 72,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: enabled
              ? scheme.secondaryContainer
              : scheme.onSurface.withValues(alpha: 0.12),
          shape: RoundedRectangleBorder(borderRadius: radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(
              icon,
              size: 32,
              color: enabled
                  ? scheme.onSecondaryContainer
                  : scheme.onSurface.withValues(alpha: 0.38),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thin capsule scrubber with elapsed / remaining times under its ends and an
/// optional [center] label (AutoMix, quality badge) between them. Touching it
/// grows the bar with a spring and slides the time labels apart.
class AppleScrubber extends StatefulWidget {
  const AppleScrubber({
    super.key,
    required this.position,
    required this.total,
    required this.playing,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onSeekBy,
    this.center,
    this.energy,
  });

  /// Phrase energy 0..1 for the wavy bar's amplitude (beat effect); null = full.
  final double? energy;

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
  State<AppleScrubber> createState() => _AppleScrubberState();
}

class _AppleScrubberState extends State<AppleScrubber> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.total.inMilliseconds;
    final max = totalMs > 0 ? totalMs.toDouble() : 1.0;
    final pos = widget.position.clamp(0.0, max);
    final remaining = Duration(milliseconds: (max - pos).round());
    String label(double ms) =>
        formatDuration(Duration(milliseconds: ms.round()));
    final base = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      fontFeatures: tabularFigures,
    );
    final seekable = totalMs > 0 && widget.onSeekBy != null;
    final curve = iosSpringCurve;
    final dur = reduceMotion(context) ? Duration.zero : curve.duration;
    final ink = PlayerInk.of(context);
    final timeColor = _active ? ink.primary : ink.secondary;
    Widget time(String text, Offset shift, TextAlign align) => AnimatedSlide(
      offset: shift,
      duration: dur,
      curve: curve,
      child: SizedBox(
        width: 56,
        child: AnimatedDefaultTextStyle(
          duration: _anim(context, 200),
          style: base!.copyWith(color: timeColor),
          textAlign: align,
          child: Text(text),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedScale(
          scale: _active ? 1.04 : 1,
          duration: dur,
          curve: curve,
          child: context.isOneUi
              ? OneUiSeekBar(
                  value: pos,
                  max: max,
                  semanticValue:
                      '${label(pos)} of ${formatDuration(widget.total)}',
                  onChanged: widget.onChanged,
                  onChangeStart: (_) => setState(() => _active = true),
                  onChangeEnd: (v) {
                    setState(() => _active = false);
                    widget.onChangeEnd?.call(v);
                  },
                )
              : WavySeekBar(
                  value: pos,
                  max: max,
                  playing: widget.playing,
                  energy: widget.energy,
                  onChanged: widget.onChanged,
                  onChangeEnd: widget.onChangeEnd,
                  onDraggingChanged: (v) {
                    if (_active != v) setState(() => _active = v);
                  },
                  semanticValue:
                      '${label(pos)} of ${formatDuration(widget.total)}',
                  semanticIncreasedValue:
                      '${label((pos + AppleScrubber._step.inMilliseconds).clamp(0.0, max))} of ${formatDuration(widget.total)}',
                  semanticDecreasedValue:
                      '${label((pos - AppleScrubber._step.inMilliseconds).clamp(0.0, max))} of ${formatDuration(widget.total)}',
                  onIncrease: seekable
                      ? () => widget.onSeekBy!(AppleScrubber._step)
                      : null,
                  onDecrease: seekable
                      ? () => widget.onSeekBy!(-AppleScrubber._step)
                      : null,
                ),
        ),
        SizedBox(
          height: 24,
          child: Row(
            children: [
              time(label(pos), Offset(_active ? -0.09 : 0, 0), TextAlign.start),
              Expanded(
                child: AnimatedOpacity(
                  opacity: _active ? 0 : 1,
                  duration: _anim(context, 180),
                  child: Center(child: widget.center),
                ),
              ),
              time(
                totalMs > 0 ? '-${formatDuration(remaining)}' : '',
                Offset(_active ? 0.09 : 0, 0),
                TextAlign.end,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Small centered label under the scrubber: "AutoMix" while two songs overlap,
/// else a quiet format badge. Both are small Liquid Glass capsules.
class AppleScrubberLabel extends StatelessWidget {
  const AppleScrubberLabel({super.key, required this.mixing, this.format});

  final bool mixing;

  /// File format such as "MP3"; null shows nothing when not mixing.
  final String? format;

  @override
  Widget build(BuildContext context) {
    final apple = context.isApple;
    final oneUi = context.isOneUi;
    // White ink over the art (Apple and One UI).
    final onArtInk = apple || oneUi;
    final scheme = Theme.of(context).colorScheme;
    final ink = PlayerInk.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: ink.secondary,
      fontSize: 11,
      fontWeight: FontWeight.w700,
    );
    // Small capsule: Liquid Glass in the Apple style, a tonal chip in Material.
    Widget capsule({
      required Key key,
      required EdgeInsets padding,
      required Widget child,
      bool strong = false,
    }) {
      if (oneUi) {
        // One UI: a solid translucent white capsule.
        return DecoratedBox(
          key: key,
          decoration: BoxDecoration(
            color: strong ? OnArt.track : OnArt.fill,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(padding: padding, child: child),
        );
      }
      if (!apple) {
        return DecoratedBox(
          key: key,
          decoration: BoxDecoration(
            color: strong
                ? scheme.secondaryContainer
                : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Padding(padding: padding, child: child),
        );
      }
      return LiquidGlass(
        key: key,
        onArt: true,
        blur: 12,
        shadow: false,
        pressed: strong,
        child: Padding(padding: padding, child: child),
      );
    }

    Widget? child;
    if (mixing) {
      child = Semantics(
        liveRegion: true,
        label: 'AutoMix is blending into the next song',
        excludeSemantics: true,
        child: capsule(
          key: const ValueKey('automix-chip'),
          strong: true,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 11,
                color: onArtInk ? OnArt.primary : scheme.onSecondaryContainer,
              ),
              const SizedBox(width: 4),
              Text(
                'AutoMix',
                style: style?.copyWith(
                  color: onArtInk ? OnArt.primary : scheme.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (format != null && format!.isNotEmpty) {
      child = capsule(
        key: const ValueKey('quality-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(format!, style: style),
      );
    }
    return AnimatedSwitcher(
      duration: _anim(context, 320),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => ScaleTransition(
        scale: Tween<double>(begin: 0.85, end: 1).animate(a),
        child: FadeTransition(opacity: a, child: child),
      ),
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

/// Set by [AppleGlassSheet]: rows inside draw translucent cells instead of
/// solid grouped ones.
class AppleGlassScope extends InheritedWidget {
  const AppleGlassScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppleGlassScope>() != null;

  @override
  bool updateShouldNotify(AppleGlassScope old) => false;
}

/// Liquid Glass panel with rounded top corners for sheets that open over the
/// player (queue): the art-tinted page shows through, blurred and saturated.
class AppleSheetSurface extends StatelessWidget {
  const AppleSheetSurface({super.key, required this.child});

  final Widget child;

  static const double radius = 28;

  @override
  Widget build(BuildContext context) {
    return AppleGlassScope(
      child: LiquidGlass(
        onArt: true,
        blur: 34,
        shadow: false,
        radius: const BorderRadius.vertical(top: Radius.circular(radius)),
        // A dark veil keeps white text readable over bright covers and light
        // themes (white secondary text needs about 4.5:1 on the veiled blur).
        tint: Colors.black.withValues(alpha: 0.5),
        child: child,
      ),
    );
  }
}

final ThemeData _darkApple = AppTheme.buildApple(Brightness.dark);

/// A shrink-wrapped Liquid Glass sheet (sleep timer, tuning, transitions,
/// lyrics source, track actions) with a grabber. Its content is themed with
/// the dark Apple theme whatever the app brightness, since it floats over the
/// art background.
class AppleGlassSheet extends StatelessWidget {
  const AppleGlassSheet({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _darkApple,
      child: AppleSheetSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            const DecoratedBox(
              decoration: BoxDecoration(
                color: OnArt.tertiary,
                borderRadius: BorderRadius.all(Radius.circular(3)),
              ),
              child: SizedBox(width: 36, height: 5),
            ),
            const SizedBox(height: 12),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

/// One inset-grouped row group: rounded cells with hairline separators, as in
/// the Apple sheets (sleep timer, transitions). Translucent over glass.
class AppleGroup extends StatelessWidget {
  const AppleGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = context.apple;
    if (t == null) {
      // Material: connected tonal tiles, large outer and small inner corners.
      final scheme = Theme.of(context).colorScheme;
      return Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 2),
            Material(
              color: scheme.surfaceContainerHighest,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: groupedRadius(i, children.length),
              ),
              child: children[i],
            ),
          ],
        ],
      );
    }
    final glass = AppleGlassScope.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppleTokens.cellRadius),
      child: ColoredBox(
        color: glass ? const Color(0x1AFFFFFF) : t.groupedCell,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Divider(
                    height: 0.5,
                    thickness: 0.5,
                    color: glass ? const Color(0x24FFFFFF) : t.separator,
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
    final t = context.layoutTokens;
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
                AnimatedScale(
                  scale: selected ? 1 : 0,
                  duration: _anim(context, 320),
                  curve: Curves.easeOutBack,
                  child: Icon(Icons.check_rounded, size: 22, color: t.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
