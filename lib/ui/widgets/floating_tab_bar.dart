import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'glass/glass_tab_bar.dart' show GlassTabItem;

/// Material counterpart of the Apple floating tab bar: a rounded, elevated M3
/// surface holding a [NavigationBar], floating above the content at the same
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

  static const double fullHeight = 72;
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
                elevation: 3,
                shadowColor: scheme.shadow,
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
                              child: NavigationBarTheme(
                                data: NavigationBarTheme.of(context).copyWith(
                                  height: fullHeight,
                                  backgroundColor: Colors.transparent,
                                  surfaceTintColor: Colors.transparent,
                                  elevation: 0,
                                ),
                                child: NavigationBar(
                                  selectedIndex: index,
                                  onDestinationSelected: onSelected,
                                  destinations: [
                                    for (final d in items)
                                      NavigationDestination(
                                        icon: Icon(d.$1),
                                        selectedIcon: Icon(d.$2),
                                        label: d.$3,
                                      ),
                                  ],
                                ),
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
