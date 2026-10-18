import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoSearchTextField;
import 'package:flutter/material.dart';

import '../theme/apple_style.dart';

// Reusable pieces of the Apple Music style (see docs/APPLE_STYLE_SPEC.md).
// Everything here reads colours from [AppleTokens]; callers only build these
// when `context.isApple` is true, but each widget falls back to the light
// tokens so it never throws without the extension.

AppleTokens _tokens(BuildContext context) => context.apple ?? AppleTokens.light;

/// Translucent blurred material used by the tab bar, mini player and the
/// collapsed navigation bar: backdrop blur, bar colour, optional hairline.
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
    final t = _tokens(context);
    final body = ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: AppleTokens.barBlur,
          sigmaY: AppleTokens.barBlur,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.barMaterial,
            borderRadius: radius,
            border: border ? Border.all(color: t.separator, width: 0.5) : null,
          ),
          child: child,
        ),
      ),
    );
    if (!shadow) return body;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: t.isDark ? 0.5 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: body,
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
  });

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
    return Material(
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
            if (separator)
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
  }
}

/// Uppercase 13 pt section label above a group (or a footer below it).
class AppleGroupLabel extends StatelessWidget {
  const AppleGroupLabel(this.text, {super.key, this.upper = true});

  final String text;
  final bool upper;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          upper ? text.toUpperCase() : text,
          style: Theme.of(context).textTheme.bodySmall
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
            padding: const EdgeInsets.symmetric(horizontal: AppleTokens.edge),
            child: Material(
              color: t.groupedCell,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppleTokens.cellRadius),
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
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AppleGroupLabel(footer!, upper: false),
            ),
        ],
      ),
    );
  }
}

/// Segmented choice used for Settings > Appearance (iOS segmented control).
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
    final t = _tokens(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.fill,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          for (final (v, label) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: v == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: v == value ? t.elevated : Colors.transparent,
                      borderRadius: BorderRadius.circular(7),
                      boxShadow: v == value
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.12),
                                blurRadius: 3,
                                offset: const Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      label,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: t.label,
                        fontWeight: v == value
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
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
              child: Text(title, style: theme.textTheme.headlineSmall),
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
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Back',
    icon: const Icon(Icons.chevron_left_rounded, size: 32),
    onPressed: () => Navigator.of(context).maybePop(),
  );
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
    final t = _tokens(context);
    final range = maxExtent - minExtent;
    // 0 = fully expanded, 1 = collapsed.
    final collapse = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    final inline = largeTitle ? ((collapse - 0.6) / 0.4).clamp(0.0, 1.0) : 1.0;
    final bar = Stack(
      fit: StackFit.expand,
      children: [
        // Blur and hairline fade in as the large title scrolls under.
        Opacity(
          opacity: inline,
          child: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: AppleTokens.barBlur,
                sigmaY: AppleTokens.barBlur,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: t.barMaterial,
                  border: Border(
                    bottom: BorderSide(color: t.separator, width: 0.5),
                  ),
                ),
              ),
            ),
          ),
        ),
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
  });

  final String title;
  final List<Widget> slivers;
  final List<Widget> actions;
  final bool grouped;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    return Scaffold(
      backgroundColor: grouped ? t.groupedBackground : t.background,
      body: CustomScrollView(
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
    return Padding(
      padding: margin,
      child: SizedBox(
        height: 36,
        child: CupertinoSearchTextField(
          controller: controller,
          onChanged: onChanged,
          onTap: onTap,
          placeholder: placeholder,
          backgroundColor: t.fill,
          borderRadius: BorderRadius.circular(10),
          itemColor: t.secondaryLabel,
          style: style,
          placeholderStyle: style?.copyWith(color: t.secondaryLabel),
          padding: const EdgeInsetsDirectional.fromSTEB(6, 0, 6, 0),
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
  const _Pill({required this.icon, required this.label, this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = _tokens(context);
    return SizedBox(
      height: 50,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 26),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: t.fill,
          foregroundColor: t.accent,
          disabledBackgroundColor: t.secondaryFill,
          disabledForegroundColor: t.tertiaryLabel,
          minimumSize: const Size(0, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _tokens(context);
    final width = MediaQuery.sizeOf(context).width;
    final side = (width * 0.64).clamp(160.0, 320.0);
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppleTokens.largeArtRadius),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: t.isDark ? 0.5 : 0.22),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppleTokens.largeArtRadius),
            child: art,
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
            child: Text(
              subtitle!,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                color: t.accent,
                fontWeight: FontWeight.w400,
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

/// Small animated equaliser-bars glyph marking the playing row. Bars hold
/// still when [playing] is false or animations are disabled.
class AppleNowPlayingBars extends StatefulWidget {
  const AppleNowPlayingBars({
    super.key,
    this.color,
    this.playing = true,
    this.size = 16,
  });

  final Color? color;
  final bool playing;
  final double size;

  @override
  State<AppleNowPlayingBars> createState() => _AppleNowPlayingBarsState();
}

class _AppleNowPlayingBarsState extends State<AppleNowPlayingBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AppleNowPlayingBars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final animate =
        widget.playing &&
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (animate && !_c.isAnimating) {
      _c.repeat();
    } else if (!animate && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? _tokens(context).accent;
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            painter: _BarsPainter(color, _c.value, widget.playing),
          ),
        ),
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.color, this.t, this.playing);

  final Color color;
  final double t;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 4;
    final w = size.width / (bars * 2 - 1);
    final paint = Paint()..color = color;
    for (var i = 0; i < bars; i++) {
      final phase = (t + i * 0.23) * 6.2831853;
      final base = playing
          ? 0.35 + 0.65 * (0.5 + 0.5 * math.sin(phase + i))
          : 0.4;
      final h = size.height * base;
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
  bool shouldRepaint(_BarsPainter old) =>
      old.t != t || old.color != color || old.playing != playing;
}
