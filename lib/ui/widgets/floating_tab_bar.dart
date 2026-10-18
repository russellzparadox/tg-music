import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'glass/glass_tab_bar.dart' show GlassTabItem;

/// Material counterpart of the Apple floating tab bar: a compact (64dp),
/// softly elevated M3 pill with five icon + label destinations and a sliding
/// tonal indicator, floating above the content at the same
/// place as the glass pill. [minimized] (0..1) shrinks it to a compact pill
/// showing only the selected destination, left aligned; tapping it calls
/// [onExpand].
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({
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

  static const double fullHeight = 64;
  static const double compactHeight = 56;
  static const double compactWidth = 72;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = minimized.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, box) {
        final full = box.maxWidth.isFinite ? box.maxWidth : 360.0;
        final width = lerpDouble(full, compactWidth, m)!;
        final height = lerpDouble(fullHeight, compactHeight, m)!;
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: RepaintBoundary(
            child: SizedBox(
              width: width,
              height: height,
              child: Material(
                key: const ValueKey('floating-tab-bar'),
                color: scheme.surfaceContainer,
                elevation: 2,
                shadowColor: scheme.shadow.withValues(alpha: 0.3),
                surfaceTintColor: scheme.surfaceTint,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(height / 2),
                ),
                clipBehavior: Clip.antiAlias,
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
                        Positioned.fill(
                          child: IgnorePointer(
                            ignoring: m > 0.5,
                            child: Opacity(
                              opacity: (1 - m * 1.6).clamp(0.0, 1.0),
                              child: _TabRow(
                                items: items,
                                index: index,
                                onSelected: onSelected,
                              ),
                            ),
                          ),
                        ),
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
                                  child: InkWell(
                                    onTap: onExpand,
                                    child: Center(
                                      child: Icon(
                                        items[index].$2,
                                        color: scheme.onSecondaryContainer,
                                      ),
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
        );
      },
    );
  }
}

/// Equal-width destinations with a tonal indicator that slides between them.
class _TabRow extends StatelessWidget {
  const _TabRow({
    required this.items,
    required this.index,
    required this.onSelected,
  });

  final List<GlassTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  static const double _indicatorW = 56, _indicatorH = 32;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final n = items.length;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 320);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / n;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: dur,
                curve: Curves.easeOutBack,
                left: index * w + (w - _indicatorW) / 2,
                top: 8,
                width: _indicatorW,
                height: _indicatorH,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(_indicatorH / 2),
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < n; i++)
                    Expanded(
                      child: _TabItem(
                        item: items[i],
                        selected: i == index,
                        onTap: () => onSelected(i),
                        duration: dur,
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.item,
    required this.selected,
    required this.onTap,
    required this.duration,
  });

  final GlassTabItem item;
  final bool selected;
  final VoidCallback onTap;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.$3,
      excludeSemantics: true,
      onTap: onTap,
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.rectangle,
        borderRadius: BorderRadius.circular(24),
        radius: 36,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            SizedBox(
              height: _TabRow._indicatorH,
              child: Center(
                child: AnimatedSwitcher(
                  duration: duration,
                  child: Icon(
                    selected ? item.$2 : item.$1,
                    key: ValueKey(selected),
                    size: 24,
                    color: color,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              item.$3,
              maxLines: 1,
              overflow: TextOverflow.clip,
              softWrap: false,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: 11,
                height: 1.1,
                letterSpacing: 0.2,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
