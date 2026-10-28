import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoSearchTextField;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import '../../state/ui_providers.dart';
import '../theme/apple_style.dart';
import '../theme/expressive_motion.dart';
import '../theme/expressive_shapes.dart';
import '../theme/oneui_style.dart';
import 'glass/effects_scope.dart';
import 'glass/glass_motion.dart';
import 'glass/liquid_glass.dart';
import 'oneui_shell.dart';

// Reusable layout pieces of the Apple Music style (see
// docs/APPLE_STYLE_SPEC.md), shared with the Material style: the placement is
// the same in both, only the visuals differ. Colours come from
// [AppleTokens] (the Apple extension, or the same roles read from the
// Material colour scheme); glass, hairlines and iOS controls are Apple-only
// and Material draws M3 surfaces, buttons and ripples instead.

AppleTokens _tokens(BuildContext context) => context.layoutTokens;

/// Liquid Glass bar material (a thin wrapper over [LiquidGlass]) for floating
/// bars and pills that are not worth their own widget.
class AppleBlur extends StatelessWidget {
  const AppleBlur({
    super.key,
    required this.child,
    this.radius = BorderRadius.zero,
    this.border = false,
    this.shadow = false,
  });

  final Widget child;
  final BorderRadius radius;

  /// Draw a hairline border (floating pills).
  final bool border;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    if (!context.isApple) {
      // Material: a tonal M3 surface instead of glass.
      return Material(
        color: _tokens(context).barMaterial,
        elevation: shadow ? 3 : 0,
        shape: RoundedRectangleBorder(borderRadius: radius),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
    }
    // Liquid Glass: see-through blurred backdrop with a specular rim (the
    // rim replaces the hairline).
    return LiquidGlass(
      radius: radius,
      blur: AppleTokens.barBlur * 0.7,
      shadow: shadow,
      child: child,
    );
  }
}

/// Full-bleed glass strip for top bars: blurred, saturated backdrop and a
/// hairline whose strength follows [amount] (0..1). The strength goes into the
/// blur sigma and tint alpha, never an Opacity layer: that would make the
/// BackdropFilter blur an empty layer instead of the content beneath.
class AppleGlassBackdrop extends StatelessWidget {
  const AppleGlassBackdrop({super.key, required this.amount});

  final double amount;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    final a = amount.clamp(0.0, 1.0);
    if (a <= 0) return const SizedBox.shrink();
    if (!context.isApple) {
      // Material: the top bar turns into a tonal surface once content scrolls
      // under it, no blur.
      return DecoratedBox(
        decoration: BoxDecoration(color: t.barMaterial.withValues(alpha: a)),
      );
    }
    if (!context.heavyEffects) {
      // No blur: a plain opaque bar colour whose strength follows [amount].
      return DecoratedBox(
        decoration: BoxDecoration(
          color: t.barMaterial.withValues(alpha: (0.96 * a).clamp(0.0, 1.0)),
          border: Border(
            bottom: BorderSide(
              color: t.separator.withValues(alpha: t.separator.a * a),
              width: 0.5,
            ),
          ),
        ),
      );
    }
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.compose(
          outer: const ColorFilter.matrix(<double>[
            1.5, -0.25, -0.25, 0, 0, //
            -0.25, 1.5, -0.25, 0, 0, //
            -0.25, -0.25, 1.5, 0, 0, //
            0, 0, 0, 1, 0,
          ]),
          inner: ImageFilter.blur(sigmaX: 24 * a, sigmaY: 24 * a),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.barMaterial.withValues(alpha: t.barMaterial.a * 0.62 * a),
            border: Border(
              bottom: BorderSide(
                color: t.separator.withValues(alpha: t.separator.a * a),
                width: 0.5,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chevron shown at the trailing edge of navigation cells.
class AppleChevron extends StatelessWidget {
  const AppleChevron({super.key});

  @override
  Widget build(BuildContext context) => Icon(
    Icons.chevron_right_rounded,
    size: 22,
    color: _tokens(context).tertiaryLabel,
  );
}

/// iOS Settings-style icon: a white glyph on a small rounded coloured square.
class AppleIconSquare extends StatelessWidget {
  const AppleIconSquare(this.icon, {super.key, this.color, this.size = 30});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color ?? _tokens(context).accent,
        borderRadius: BorderRadius.circular(size * 0.23),
      ),
      child: Icon(icon, size: size * 0.62, color: Colors.white),
    );
  }
}

/// A cell of an inset group: [ListTile]-like with the iOS metrics (17 title,
/// 13 secondary subtitle, optional chevron).
class AppleCell extends StatelessWidget {
  const AppleCell({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.chevron = false,
    this.onTap,
    this.destructive = false,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool chevron;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _tokens(context);
    return ListTile(
      leading: leading,
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          color: destructive ? theme.colorScheme.error : t.label,
        ),
      ),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing:
          trailing ?? (chevron && onTap != null ? const AppleChevron() : null),
      onTap: onTap,
    );
  }
}

/// Library-style list row: 48 leading art, 17 title, 13 secondary subtitle,
/// optional trailing widget, hairline separator that starts at the text.
class AppleListRow extends StatelessWidget {
  const AppleListRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.separator = true,
    this.staggerIndex,
    this.staggerId,
  });

  /// Position in the list: the row fades and rises in once, staggered by it
  /// (null = no entrance animation).
  final int? staggerIndex;
  final Object? staggerId;
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _tokens(context);
    final row = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: Row(
                  children: [
                    SizedBox(width: 48, height: 48, child: leading),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: titleColor ?? t.label,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                    ?trailing,
                    if (trailing == null) const SizedBox(width: 8),
                  ],
                ),
              ),
            ),
            if (separator && context.isApple)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 76,
                color: t.separator,
              ),
          ],
        ),
      ),
    );
    return staggerIndex == null
        ? row
        : StaggerIn(index: staggerIndex!, id: staggerId, child: row);
  }
}

/// Uppercase 13 pt section label above a group (or a footer below it).
class AppleGroupLabel extends StatelessWidget {
  const AppleGroupLabel(
    this.text, {
    super.key,
    this.upper = true,
    this.footer = false,
  });

  final String text;
  final bool upper;

  /// A footer is explanatory text under a group: quiet body text in every
  /// style, not the heading style.
  final bool footer;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    final apple = context.isApple;
    final oneUi = context.isOneUi;
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(apple ? 32 : 24, 0, apple ? 32 : 24, 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          upper && apple ? text.toUpperCase() : text,
          style: footer
              ? theme.textTheme.bodySmall?.copyWith(
                  color: oneUi
                      ? theme.colorScheme.onSurfaceVariant
                      : t.secondaryLabel,
                  fontWeight: FontWeight.w400,
                )
              : oneUi
              // One UI section header: 14 w700 in the accent.
              ? theme.textTheme.titleSmall?.copyWith(color: t.accent)
              : (apple ? theme.textTheme.bodySmall : theme.textTheme.labelLarge)
                    ?.copyWith(color: t.secondaryLabel),
        ),
      ),
    );
  }
}

/// iOS inset-grouped section: optional uppercase header, rounded cell group
/// with hairline separators, optional footer. 16 pt side margin.
class AppleGroup extends StatelessWidget {
  const AppleGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
    this.separatorInset = 16,
    this.margin = const EdgeInsets.only(bottom: 24),
  });

  final List<Widget> children;
  final String? header;
  final String? footer;

  /// Start inset of the hairline between cells (use ~60 under leading icons).
  final double separatorInset;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null) AppleGroupLabel(header!),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.isOneUi ? 12 : AppleTokens.edge,
            ),
            child: context.isApple || context.isOneUi
                ? Material(
                    color: t.groupedCell,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        context.isOneUi
                            ? OneUiTokens.cardRadius
                            : AppleTokens.cellRadius,
                      ),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < children.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: separatorInset,
                              color: t.separator,
                            ),
                          children[i],
                        ],
                      ],
                    ),
                  )
                // Material: a connected group of tonal tiles, large outer and
                // small inner corners.
                : Column(
                    children: [
                      for (var i = 0; i < children.length; i++) ...[
                        if (i > 0) const SizedBox(height: 2),
                        Material(
                          color: t.groupedCell,
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            borderRadius: groupedRadius(i, children.length),
                          ),
                          child: children[i],
                        ),
                      ],
                    ],
                  ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AppleGroupLabel(footer!, upper: false, footer: true),
            ),
        ],
      ),
    );
  }
}

/// iOS 26 segmented control: a glass thumb slides (and stretches) between the
/// segments on a spring. Used for Settings > Appearance and the Albums /
/// Genres switch.
class AppleSegmented<T> extends StatelessWidget {
  const AppleSegmented({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    if (!context.isApple) {
      return SizedBox(
        width: double.infinity,
        child: SegmentedButton<T>(
          showSelectedIcon: false,
          segments: [
            for (final (v, label) in options)
              ButtonSegment(value: v, label: Text(label)),
          ],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      );
    }
    final t = _tokens(context);
    final n = options.length;
    final index = options.indexWhere((o) => o.$1 == value);
    final visual = Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.fill,
        borderRadius: BorderRadius.circular(11),
      ),
      child: SizedBox(
        height: 32,
        child: LayoutBuilder(
          builder: (context, box) {
            final segW = box.maxWidth / n;
            return Stack(
              children: [
                if (index >= 0)
                  Positioned.fill(
                    child: SpringValue(
                      value: index.toDouble(),
                      builder: (context, pos, velocity, _) {
                        final stretch = dropletStretch(velocity) * segW;
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              left: pos * segW - stretch / 2,
                              width: segW + stretch,
                              top: 0,
                              bottom: 0,
                              child: LiquidGlass(
                                key: const ValueKey('segmented-thumb'),
                                radius: BorderRadius.circular(9),
                                blur: 0,
                                shadow: false,
                                pressed: true,
                                tint: t.isDark
                                    ? Colors.white.withValues(alpha: 0.10)
                                    : Colors.white.withValues(alpha: 0.55),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                Row(
                  children: [
                    for (final (v, label) in options)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: v == value,
                          inMutuallyExclusiveGroup: true,
                          onTap: () => onChanged(v),
                          child: ExcludeSemantics(
                            child: Container(
                              height: 32,
                              alignment: Alignment.center,
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 180),
                                style: Theme.of(context).textTheme.labelMedium!
                                    .copyWith(
                                      color: t.label,
                                      fontWeight: v == value
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                child: Text(label),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    // 32 dp look, 48 dp hit area: one detector over the control plus 8 dp
    // above and below, mapping the tap to its segment.
    return LayoutBuilder(
      builder: (context, outer) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final i = (d.localPosition.dx / outer.maxWidth * n).floor().clamp(
            0,
            n - 1,
          );
          onChanged(options[i].$1);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: visual,
        ),
      ),
    );
  }
}

/// Section header for horizontal shelves: 22 bold title, optional accent
/// "See All" with a chevron.
class AppleSectionHeader extends StatelessWidget {
  const AppleSectionHeader(this.title, {super.key, this.onSeeAll});

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _tokens(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppleTokens.edge, 16, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                // One UI: a 14 w700 section header in the accent.
                style: context.isOneUi
                    ? theme.textTheme.titleSmall?.copyWith(color: t.accent)
                    : theme.textTheme.headlineSmall,
              ),
            ),
          ),
          if (onSeeAll != null)
            TextButton(
              onPressed: onSeeAll,
              style: TextButton.styleFrom(
                foregroundColor: t.accent,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 36),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [Text('See All'), Icon(Icons.chevron_right_rounded)],
              ),
            ),
        ],
      ),
    );
  }
}

/// Large-title navigation bar for a [CustomScrollView]: the title is 34 bold
/// and left aligned while at rest, then collapses to a centered 17 semibold
/// inline title on a translucent blurred bar with a hairline.
class AppleNavBar extends StatelessWidget {
  const AppleNavBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.largeTitle = true,
  });

  final String title;

  /// Replaces the automatic back chevron.
  final Widget? leading;
  final List<Widget> actions;
  final bool largeTitle;

  static const double _toolbar = 44;
  static const double _large = 52;

  @override
  Widget build(BuildContext context) {
    if (context.isOneUi && oneUiTallHeader(context)) {
      return OneUiSliverTitle(
        title: title,
        leading:
            leading ??
            (Navigator.of(context).canPop() ? const _BackChevron() : null),
        actions: actions,
        largeTitle: largeTitle,
      );
    }
    final top = MediaQuery.paddingOf(context).top;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _NavBarDelegate(
        title: title,
        top: top,
        leading:
            leading ??
            (Navigator.of(context).canPop() ? const _BackChevron() : null),
        actions: actions,
        largeTitle: largeTitle,
      ),
    );
  }
}

class _BackChevron extends StatelessWidget {
  const _BackChevron();

  @override
  Widget build(BuildContext context) {
    if (!context.isApple) {
      return IconButton(
        tooltip: 'Back',
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => Navigator.of(context).maybePop(),
      );
    }
    return Pressable(
      child: IconButton(
        tooltip: 'Back',
        icon: const Icon(Icons.chevron_left_rounded, size: 32),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}

class _NavBarDelegate extends SliverPersistentHeaderDelegate {
  _NavBarDelegate({
    required this.title,
    required this.top,
    required this.leading,
    required this.actions,
    required this.largeTitle,
  });

  final String title;
  final double top;
  final Widget? leading;
  final List<Widget> actions;
  final bool largeTitle;

  @override
  double get minExtent => top + AppleNavBar._toolbar;

  @override
  double get maxExtent =>
      top + AppleNavBar._toolbar + (largeTitle ? AppleNavBar._large : 0);

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final range = maxExtent - minExtent;
    // 0 = fully expanded, 1 = collapsed.
    final collapse = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    final inline = largeTitle ? ((collapse - 0.6) / 0.4).clamp(0.0, 1.0) : 1.0;
    final bar = Stack(
      fit: StackFit.expand,
      children: [
        // Glass fades in as the large title scrolls under. The strength goes
        // into the blur sigma and tint alpha: an Opacity layer around a
        // BackdropFilter would blur an empty layer instead of the content.
        if (inline > 0)
          Positioned.fill(child: AppleGlassBackdrop(amount: inline)),
        Positioned(
          top: top,
          left: 0,
          right: 0,
          height: AppleNavBar._toolbar,
          child: Row(
            children: [
              SizedBox(width: leading == null ? 16 : 4),
              ?leading,
              Expanded(
                child: Center(
                  child: Opacity(
                    opacity: inline,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
              ...actions,
              const SizedBox(width: 4),
            ],
          ),
        ),
        if (largeTitle)
          Positioned(
            left: AppleTokens.edge,
            right: AppleTokens.edge,
            bottom: 6,
            child: Opacity(
              opacity: (1 - collapse * 1.6).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 1 - 0.14 * collapse,
                alignment: Alignment.bottomLeft,
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineLarge,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Material(color: Colors.transparent, child: bar);
  }

  @override
  bool shouldRebuild(_NavBarDelegate old) =>
      old.title != title ||
      old.top != top ||
      old.leading != leading ||
      old.actions != actions ||
      old.largeTitle != largeTitle;
}

/// A scrolling page with a large-title bar, used by secondary screens
/// (settings and other forms). [grouped] picks the grouped background.
class AppleScrollPage extends StatelessWidget {
  const AppleScrollPage({
    super.key,
    required this.title,
    required this.slivers,
    this.actions = const [],
    this.grouped = true,
    this.bottomPadding = 32,
    this.controller,
  });

  final String title;
  final List<Widget> slivers;

  /// Optional scroll controller of the page (e.g. to follow a live log).
  final ScrollController? controller;
  final List<Widget> actions;
  final bool grouped;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    return Scaffold(
      backgroundColor: grouped ? t.groupedBackground : t.background,
      body: CustomScrollView(
        controller: controller,
        slivers: [
          AppleNavBar(title: title, actions: actions),
          ...slivers,
          SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
        ],
      ),
    );
  }
}

/// iOS search field: 36 high, 10 radius, fill colour, magnifier, "Search".
class AppleSearchField extends StatelessWidget {
  const AppleSearchField({
    super.key,
    this.controller,
    this.onChanged,
    this.onTap,
    this.placeholder = 'Search',
    this.readOnly = false,
    this.margin = const EdgeInsets.fromLTRB(
      AppleTokens.edge,
      4,
      AppleTokens.edge,
      8,
    ),
  });

  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final String placeholder;
  final bool readOnly;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    final style = Theme.of(context).textTheme.bodyLarge;
    if (!context.isApple) {
      return Padding(
        padding: margin,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          onTap: onTap,
          readOnly: readOnly,
          style: style,
          decoration: InputDecoration(
            hintText: placeholder,
            prefixIcon: const Icon(Icons.search_rounded),
            filled: true,
            fillColor: t.fill,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(Corners.full)),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: margin,
      child: LiquidGlass(
        radius: BorderRadius.circular(18),
        blur: 0,
        shadow: false,
        tint: t.fill,
        child: SizedBox(
          height: 36,
          child: CupertinoSearchTextField(
            controller: controller,
            onChanged: onChanged,
            onTap: onTap,
            placeholder: placeholder,
            backgroundColor: Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            itemColor: t.secondaryLabel,
            style: style,
            placeholderStyle: style?.copyWith(color: t.secondaryLabel),
            padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 8, 0),
          ),
        ),
      ),
    );
  }
}

/// Play / Shuffle pill pair under an album-style header.
class ApplePillButtons extends StatelessWidget {
  const ApplePillButtons({
    super.key,
    required this.onPlay,
    required this.onShuffle,
    this.enabled = true,
  });

  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppleTokens.edge,
        vertical: 12,
      ),
      child: Row(
        children: [
          Expanded(
            child: _Pill(
              icon: Icons.play_arrow_rounded,
              label: 'Play',
              primary: true,
              onPressed: enabled ? onPlay : null,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _Pill(
              icon: Icons.shuffle_rounded,
              label: 'Shuffle',
              onPressed: enabled ? onShuffle : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    this.onPressed,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// Material only: the Play pill is filled, Shuffle is tonal.
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    final enabled = onPressed != null;
    if (!context.isApple) {
      final style = FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        textStyle: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: 17),
      );
      final icon = Icon(this.icon, size: 26);
      final text = Text(label);
      return primary
          ? FilledButton.icon(
              style: style,
              onPressed: onPressed,
              icon: icon,
              label: text,
            )
          : FilledButton.tonalIcon(
              style: style,
              onPressed: onPressed,
              icon: icon,
              label: text,
            );
    }
    final color = enabled ? t.accent : t.tertiaryLabel;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: Pressable(
        enabled: enabled,
        onTap: onPressed,
        builder: (context, pressed) => LiquidGlass(
          radius: BorderRadius.circular(14),
          blur: 14,
          shadow: false,
          pressed: pressed,
          tint: t.fill,
          child: SizedBox(
            height: 50,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 26, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(fontSize: 17, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Album-style detail header: big centered art with a soft shadow, bold
/// title, accent subtitle, secondary meta line, then Play / Shuffle pills.
class AppleDetailHeader extends StatelessWidget {
  const AppleDetailHeader({
    super.key,
    required this.art,
    required this.title,
    this.subtitle,
    this.meta,
    required this.onPlay,
    required this.onShuffle,
    this.canPlay = true,
    this.circularArt = false,
    this.onSubtitleTap,
  });

  /// The cover widget, expected to expand to a square (e.g. `CoverArt` with a
  /// null size). Wrapped here in the radius and shadow.
  final Widget art;
  final String title;
  final String? subtitle;
  final String? meta;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final bool canPlay;

  /// Clips the art to a circle (artists) instead of the album shape.
  final bool circularArt;

  /// Makes the subtitle a tappable link (e.g. the album's artist). When null
  /// the subtitle is plain text.
  final VoidCallback? onSubtitleTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _tokens(context);
    final width = MediaQuery.sizeOf(context).width;
    final side = (width * 0.64).clamp(160.0, 320.0);
    return Column(
      children: [
        const SizedBox(height: 8),
        _ParallaxArt(
          side: side,
          child: context.isApple
              ? Container(
                  width: side,
                  height: side,
                  decoration: BoxDecoration(
                    shape: circularArt ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: circularArt
                        ? null
                        : BorderRadius.circular(AppleTokens.largeArtRadius),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: t.isDark ? 0.5 : 0.22,
                        ),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: circularArt
                      ? ClipOval(child: art)
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(
                            AppleTokens.largeArtRadius,
                          ),
                          child: art,
                        ),
                )
              // Material: the same big centered art in an expressive shape.
              : SizedBox(
                  width: side,
                  height: side,
                  child: circularArt
                      ? ClipOval(child: art)
                      : ClipPath(
                          clipper: PolygonClipper(MaterialShapes.cookie9Sided),
                          child: art,
                        ),
                ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall,
          ),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 24, right: 24),
            child: Semantics(
              link: onSubtitleTap != null,
              child: InkWell(
                onTap: onSubtitleTap,
                child: Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: onSubtitleTap != null
                        ? t.accent
                        : theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        if (meta != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 24, right: 24),
            child: Text(
              meta!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 4),
        ApplePillButtons(
          onPlay: onPlay,
          onShuffle: onShuffle,
          enabled: canPlay,
        ),
      ],
    );
  }
}

/// Header art that follows its scroll position: pulling past the top stretches
/// it (anchored at the top, like iOS stretchy headers), scrolling up makes it
/// drift slower than the list and shrink and fade a little. Repaints only;
/// it never relayouts.
class _ParallaxArt extends StatefulWidget {
  const _ParallaxArt({required this.side, required this.child});

  final double side;
  final Widget child;

  @override
  State<_ParallaxArt> createState() => _ParallaxArtState();
}

class _ParallaxArtState extends State<_ParallaxArt> {
  ScrollPosition? _position;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pos = Scrollable.maybeOf(context)?.position;
    if (pos != _position) {
      _position?.removeListener(_changed);
      _position = pos;
      _position?.addListener(_changed);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _position?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pos = _position;
    final px = pos != null && pos.hasPixels ? pos.pixels : 0.0;
    if (px == 0 || MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return widget.child;
    }
    final side = widget.side;
    double scale;
    double dy;
    double opacity = 1;
    if (px < 0) {
      scale = 1 + (-px / side) * 0.9;
      dy = 0;
    } else {
      final f = (px / side).clamp(0.0, 1.0);
      scale = 1 - 0.12 * f;
      dy = px * 0.35;
      opacity = 1 - 0.55 * f;
    }
    return RepaintBoundary(
      child: Opacity(
        opacity: opacity,
        child: Transform(
          alignment: Alignment.topCenter,
          transform: Matrix4.identity()
            // ignore: deprecated_member_use
            ..translate(0.0, dy)
            // ignore: deprecated_member_use
            ..scale(scale),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Small animated equaliser-bars glyph marking the playing row. It follows
/// `playerStateProvider.playing` itself: while playing the bars dance; when
/// paused or stopped they ease down to a flat, equal height over
/// [_settleDuration] and the ticker stops. Reduced motion makes both changes
/// instant and keeps the bars still.
class AppleNowPlayingBars extends ConsumerStatefulWidget {
  const AppleNowPlayingBars({super.key, this.color, this.size = 16});

  final Color? color;
  final double size;

  @override
  ConsumerState<AppleNowPlayingBars> createState() =>
      _AppleNowPlayingBarsState();
}

/// Time for the bars to ease between the flat and the animated shape.
const Duration _settleDuration = Duration(milliseconds: 200);

class _AppleNowPlayingBarsState extends ConsumerState<AppleNowPlayingBars>
    with TickerProviderStateMixin {
  /// Drives the wave. Running only while playing (and not reduced motion).
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// 1 = animated shape, 0 = flat. Eases between the two on play/pause.
  late final AnimationController _energy = AnimationController(
    vsync: this,
    value: ref.read(playerStateProvider).playing ? 1 : 0,
  )..addStatusListener(_onEnergyStatus);

  bool _playing = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _playing = ref.read(playerStateProvider).playing;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _apply(_playing);
    }
  }

  void _apply(bool playing) {
    _playing = playing;
    if (reduceMotion(context)) {
      _wave.stop();
      _energy.value = playing ? 1 : 0;
      return;
    }
    if (playing) {
      if (!_wave.isAnimating) _wave.repeat();
      _energy.animateTo(1, duration: _settleDuration, curve: Curves.easeInOut);
    } else {
      _energy.animateTo(0, duration: _settleDuration, curve: Curves.easeOut);
    }
  }

  void _onEnergyStatus(AnimationStatus status) {
    // Flat and paused: nothing left to animate, so stop the wave's ticker.
    // Check the value, not the status: animateTo reports `completed` even
    // when it eases down to 0.
    if (!_playing && _energy.value == 0) _wave.stop();
  }

  @override
  void dispose() {
    _energy.removeStatusListener(_onEnergyStatus);
    _wave.dispose();
    _energy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(playerStateProvider.select((s) => s.playing), (
      _,
      playing,
    ) {
      if (mounted) _apply(playing);
    });
    final color = widget.color ?? context.layoutTokens.accent;
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: Listenable.merge([_wave, _energy]),
          builder: (context, _) => CustomPaint(
            painter: NowPlayingBarsPainter(
              color: color,
              wave: _wave.value,
              energy: _energy.value,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the four bars. Exposed so tests can read the bar heights.
class NowPlayingBarsPainter extends CustomPainter {
  NowPlayingBarsPainter({
    required this.color,
    required this.wave,
    required this.energy,
  });

  static const int barCount = 4;

  /// Flat bar height as a fraction of the glyph height (about 25 % of max).
  static const double flatFraction = 0.25;

  final Color color;

  /// Position in the wave cycle, 0..1.
  final double wave;

  /// 0 = all bars flat and equal, 1 = fully animated.
  final double energy;

  /// Bar heights as fractions of the glyph height, one per bar.
  List<double> get heights => [for (var i = 0; i < barCount; i++) _height(i)];

  double _height(int i) {
    final phase = (wave + i * 0.23) * 6.2831853;
    final animated = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase + i));
    return flatFraction + (animated - flatFraction) * energy;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / (barCount * 2 - 1);
    final paint = Paint()..color = color;
    for (var i = 0; i < barCount; i++) {
      final h = size.height * _height(i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * w * 2, size.height - h, w, h),
          Radius.circular(w / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(NowPlayingBarsPainter old) =>
      old.wave != wave || old.energy != energy || old.color != color;
}
