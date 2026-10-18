import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Status and navigation bar icon colours for the content under them.
///
/// The app draws edge to edge, so the system bars float over the screen and
/// their icons must contrast with *our* background, not the phone's own
/// light or dark setting: a light-theme page on a dark-mode phone would
/// otherwise get white clock and battery icons on white.
///
/// [onDark] says whether the content behind the bars is dark; null follows
/// the brightness of the current [Theme]. Player screens in the Apple style
/// pass true: they are dark art whatever the app theme.
class SystemBars extends StatelessWidget {
  const SystemBars({super.key, this.onDark, required this.child});

  final bool? onDark;
  final Widget child;

  /// The overlay style for content that is dark ([dark] true) or light.
  static SystemUiOverlayStyle styleFor({required bool dark}) {
    final icons = dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: icons,
      // iOS names the bar's own brightness, the opposite of its icons'.
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarIconBrightness: icons,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = onDark ?? Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: styleFor(dark: dark),
      child: child,
    );
  }
}
