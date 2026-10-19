import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../theme/apple_style.dart';
import '../theme/oneui_style.dart';
import 'glass/glass_tab_bar.dart' show GlassTabItem;

// One UI shell pieces (Settings > Appearance > Style: One UI): the tall
// collapsing header, the flat bottom bar and the rounded card rows. The shared
// layouts call these only when [BuildContext.isOneUi] is true, so the Apple and
// Material branches stay as they were.

/// True when the One UI tall header applies: portrait and a screen tall enough
/// for it. Landscape or very short screens keep the normal large title.
bool oneUiTallHeader(BuildContext context) {
  final mq = MediaQuery.of(context);
  return mq.orientation == Orientation.portrait && mq.size.height >= 480;
}

/// The title region of the One UI header. [collapse] is 0 when the large title
/// sits centred in the region and 1 when it has moved into the 56 px bar as a
/// 20 w700 left-aligned title. [height] is the whole region, status bar
/// included, and [top] is the status bar inset.
class OneUiTitleBar extends StatelessWidget {
  const OneUiTitleBar({
    super.key,
    required this.title,
    required this.collapse,
    required this.height,
    required this.top,
    this.leading,
    this.actions = const [],
  });

  /// Height of the collapsed bar below the status bar.
  static const double toolbar = 56;

  static const double _bigSize = 32;
  static const double _smallSize = 20;

  final String title;
  final double collapse;
  final double height;
  final double top;

  /// Replaces the left inset (a back chevron on detail screens).
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.layoutTokens;
    final theme = Theme.of(context);
    final c = collapse.clamp(0.0, 1.0);
    final big = theme.textTheme.headlineLarge!;
    final edge = AppleTokens.edge;
    // Collapsed: the title starts after the leading slot and stops before the
    // actions, so it never runs under a button.
    final collapsedLeft = leading == null ? 16.0 : 4.0 + 48 + 8;
    final collapsedRight = actions.isEmpty ? 16.0 : 8.0 + 48 * actions.length;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: ColoredBox(color: t.background)),
        // The large title is centred in the region; the region shrinks on
        // scroll, so the title moves up into the bar.
        Positioned(
          top: top,
          bottom: 0,
          left: lerpDouble(edge, collapsedLeft, c),
          right: lerpDouble(edge, collapsedRight, c),
          child: Align(
            alignment: Alignment.lerp(
              Alignment.center,
              Alignment.centerLeft,
              c,
            )!,
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: big.copyWith(
                  fontSize: lerpDouble(_bigSize, _smallSize, c),
                  letterSpacing: lerpDouble(-0.4, -0.2, c),
                  color: t.label,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: top,
          left: 0,
          right: 0,
          height: toolbar,
          child: Row(
            children: [
              SizedBox(width: leading == null ? 16 : 4),
              ?leading,
              const Spacer(),
              ...actions,
              const SizedBox(width: 4),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 0.5,
          child: ColoredBox(color: t.separator.withValues(alpha: c)),
        ),
      ],
    );
  }
}

/// Sliver form of [OneUiTitleBar] for [AppleNavBar]: the header is
/// [OneUiTokens.headerFraction] of the screen tall and collapses to the 56 px
/// bar. Without [largeTitle] it is the bar alone.
class OneUiSliverTitle extends StatelessWidget {
  const OneUiSliverTitle({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.largeTitle = true,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;
  final bool largeTitle;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    final min = top + OneUiTitleBar.toolbar;
    final max = largeTitle
        ? math.max(mq.size.height * OneUiTokens.headerFraction, min)
        : min;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _OneUiSliverTitleDelegate(
        title: title,
        top: top,
        min: min,
        max: max,
        leading: leading,
        actions: actions,
      ),
    );
  }
}

class _OneUiSliverTitleDelegate extends SliverPersistentHeaderDelegate {
  _OneUiSliverTitleDelegate({
    required this.title,
    required this.top,
    required this.min,
    required this.max,
    required this.leading,
    required this.actions,
  });

  final String title;
  final double top;
  final double min;
  final double max;
  final Widget? leading;
  final List<Widget> actions;

  @override
  double get minExtent => min;

  @override
  double get maxExtent => max;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final range = max - min;
    final h = (max - shrinkOffset).clamp(min, max).toDouble();
    final collapse = range <= 0 ? 1.0 : 1 - (h - min) / range;
    return OneUiTitleBar(
      title: title,
      collapse: collapse,
      height: h,
      top: top,
      leading: leading,
      actions: actions,
    );
  }

  @override
  bool shouldRebuild(_OneUiSliverTitleDelegate old) =>
      old.title != title ||
      old.top != top ||
      old.min != min ||
      old.max != max ||
      old.leading != leading ||
      old.actions != actions;
}

/// One UI bottom bar: a flat full-width strip in the page colour (no pill).
/// The selected tab shows its icon and label in the label colour (w700) with a
/// small accent dot; the others are secondary. Sits at the bottom edge and
/// keeps the gesture inset inside its own height.
class OneUiTabBar extends StatelessWidget {
  const OneUiTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onSelected,
  });

  /// The bar height above the bottom inset.
  static const double fullHeight = 64;

  final List<GlassTabItem> items;
  final int index;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.layoutTokens;
    final theme = Theme.of(context);
    return Material(
      key: const ValueKey('oneui-tab-bar'),
      color: t.background,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: fullHeight,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _OneUiTab(
                    label: items[i].$3,
                    icon: items[i].$1,
                    selectedIcon: items[i].$2,
                    selected: i == index,
                    style: theme.textTheme.labelMedium!,
                    t: t,
                    onTap: () => onSelected(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OneUiTab extends StatelessWidget {
  const _OneUiTab({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.style,
    required this.t,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final TextStyle style;
  final AppleTokens t;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? t.label : t.secondaryLabel;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? selectedIcon : icon, size: 24, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(
                color: color,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            // The accent dot marks the selected tab.
            SizedBox(
              height: 6,
              child: Center(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: selected ? 1 : 0,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: t.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One row of a One UI card list: the rows of a list sit in one rounded card,
/// with an inset hairline between them. [index] and [count] say where the row
/// falls, so the first and last rows round the card's ends.
class OneUiCardItem extends StatelessWidget {
  const OneUiCardItem({
    super.key,
    required this.index,
    required this.count,
    required this.child,
    this.dividerInset = 16,
  });

  final int index;
  final int count;
  final Widget child;

  /// Start of the hairline under the row (about 76 under a leading cover).
  final double dividerInset;

  @override
  Widget build(BuildContext context) {
    final t = context.layoutTokens;
    final first = index == 0;
    final last = index == count - 1;
    final radius = Radius.circular(OneUiTokens.cardRadius);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Material(
        color: t.groupedCell,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.only(
            topLeft: first ? radius : Radius.zero,
            topRight: first ? radius : Radius.zero,
            bottomLeft: last ? radius : Radius.zero,
            bottomRight: last ? radius : Radius.zero,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            child,
            if (!last)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: dividerInset,
                color: t.separator,
              ),
          ],
        ),
      ),
    );
  }
}

/// Header height at rest for the One UI tall header: the screen fraction, never
/// less than the bar. Excludes the status bar, like the Apple header's resting
/// title height.
double oneUiRestingTitle(BuildContext context, double safeTop) {
  final h = MediaQuery.sizeOf(context).height * OneUiTokens.headerFraction;
  return math.max(h, safeTop + OneUiTitleBar.toolbar) - safeTop;
}

/// Puts a list row in the One UI card (rounded ends, hairlines between rows).
/// Other styles get [child] back unchanged.
Widget oneUiCardRow(
  BuildContext context, {
  required int index,
  required int count,
  required Widget child,
  double dividerInset = 76,
}) => context.isOneUi
    ? OneUiCardItem(
        index: index,
        count: count,
        dividerInset: dividerInset,
        child: child,
      )
    : child;
