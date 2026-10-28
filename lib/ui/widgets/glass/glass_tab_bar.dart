import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../theme/apple_style.dart';
import 'effects_scope.dart';
import 'glass_motion.dart';
import 'liquid_glass.dart';

/// One tab: unselected icon, selected icon, label.
typedef GlassTabItem = (IconData, IconData, String);

/// iOS 26 floating tab bar: a pill of [LiquidGlass] with a glass "droplet"
/// that slides (and stretches with its speed) to the selected tab on a spring.
/// [minimized] (0..1) shrinks the pill to a compact one showing only the
/// selected tab, left aligned; tapping it calls [onExpand].
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onSelected,
    this.minimized = 0,
    this.onExpand,
  });

  final List<GlassTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  /// 0 = full width bar, 1 = compact pill.
  final double minimized;
  final VoidCallback? onExpand;

  static const double fullHeight = 62;
  static const double compactHeight = 54;
  static const double compactWidth = 72;

  @override
  Widget build(BuildContext context) {
    final t = context.apple ?? AppleTokens.light;
    final theme = Theme.of(context);
    final m = minimized.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, box) {
        final full = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        final width = lerpDouble(full, compactWidth, m)!;
        final height = lerpDouble(fullHeight, compactHeight, m)!;
        final n = items.length;
        final itemW = (full - 8) / n;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: RepaintBoundary(
            child: SizedBox(
              width: width,
              height: height,
              child: LiquidGlass(
                key: const ValueKey('glass-tab-bar'),
                radius: BorderRadius.circular(height / 2),
                blur: 22,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: AlignmentDirectional.centerStart,
                    minWidth: 0,
                    maxWidth: full,
                    minHeight: height,
                    maxHeight: height,
                    child: SizedBox(
                      width: full,
                      height: height,
                      child: Stack(
                        children: [
                          // Full bar: droplet + every tab. Fades out as the
                          // bar shrinks.
                          Positioned.fill(
                            child: IgnorePointer(
                              ignoring: m > 0.5,
                              child: Opacity(
                                opacity: (1 - m * 1.6).clamp(0.0, 1.0),
                                child: _Full(
                                  items: items,
                                  index: index,
                                  itemW: itemW,
                                  onSelected: onSelected,
                                  t: t,
                                  style: theme.textTheme.labelSmall,
                                ),
                              ),
                            ),
                          ),
                          // Compact pill: the selected tab only.
                          if (m > 0)
                            Positioned(
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: width,
                              child: IgnorePointer(
                                ignoring: m < 0.5,
                                child: Opacity(
                                  opacity: ((m - 0.4) / 0.6).clamp(0.0, 1.0),
                                  child: Semantics(
                                    button: true,
                                    label: '${items[index].$3} tab, expand',
                                    excludeSemantics: true,
                                    onTap: onExpand,
                                    child: Pressable(
                                      onTap: onExpand,
                                      child: _TabItem(
                                        item: items[index],
                                        selected: true,
                                        t: t,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Full extends StatelessWidget {
  const _Full({
    required this.items,
    required this.index,
    required this.itemW,
    required this.onSelected,
    required this.t,
    required this.style,
  });

  final List<GlassTabItem> items;
  final int index;
  final double itemW;
  final ValueChanged<int> onSelected;
  final AppleTokens t;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // The droplet sits under the icons and rides a spring.
        Positioned.fill(
          child: SpringValue(
            value: index.toDouble(),
            builder: (context, pos, velocity, _) {
              final stretch =
                  (context.extraMotion ? dropletStretch(velocity) : 0.0) *
                  itemW;
              final left = 4 + pos * itemW - stretch / 2;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: left,
                    width: itemW + stretch,
                    top: 4,
                    bottom: 4,
                    child: LiquidGlass(
                      key: const ValueKey('glass-droplet'),
                      radius: BorderRadius.circular(28),
                      blur: 0,
                      shadow: false,
                      // Dark: the pressed lightening made a mid-grey disc that
                      // the red label failed on; keep it dim.
                      pressed: !t.isDark,
                      tint: t.isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.04),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == index,
                    label: items[i].$3,
                    excludeSemantics: true,
                    onTap: () => onSelected(i),
                    child: Pressable(
                      scale: 0.92,
                      onTap: () => onSelected(i),
                      child: _TabItem(
                        item: items[i],
                        selected: i == index,
                        t: t,
                        style: style,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.item,
    required this.selected,
    required this.t,
    required this.style,
  });

  final GlassTabItem item;
  final bool selected;
  final AppleTokens t;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final color = selected ? t.accent : t.secondaryLabel;
    // The red accent stays on the icon; on the dark droplet it is below 4.5:1
    // for 10 sp text, so the selected label reads in the primary label colour.
    final labelColor = selected && t.isDark ? t.label : color;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: color),
          duration: const Duration(milliseconds: 220),
          builder: (context, c, _) =>
              Icon(selected ? item.$2 : item.$1, size: 26, color: c),
        ),
        const SizedBox(height: 2),
        Text(
          item.$3,
          maxLines: 1,
          style: style?.copyWith(
            fontSize: 10,
            color: labelColor,
            fontWeight: selected ? FontWeight.w600 : null,
          ),
        ),
      ],
    );
  }
}
