import 'package:flutter/material.dart';

import '../theme/oneui_style.dart';

/// [showDialog] with the One UI placement: the dialog sits at the bottom of
/// the screen (near the thumb) in a 28 px rounded elevated card with 12 px
/// margins and a 20 w700 title (spec item 6). Other styles get a plain
/// [showDialog].
///
/// The dialog theme is overridden only for this route's subtree, so the
/// [AlertDialog] inside picks up the placement with no other change.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  bool useRootNavigator = true,
}) {
  final tokens = context.oneUi;
  if (tokens == null) {
    return showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      useRootNavigator: useRootNavigator,
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    useRootNavigator: useRootNavigator,
    builder: (ctx) => Theme(
      data: Theme.of(ctx).copyWith(
        dialogTheme: DialogThemeData(
          backgroundColor: tokens.elevated,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          alignment: Alignment.bottomCenter,
          insetPadding: const EdgeInsets.all(12),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(
              Radius.circular(OneUiTokens.sheetRadius),
            ),
          ),
          titleTextStyle: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: tokens.label,
          ),
          contentTextStyle: TextStyle(
            fontSize: 15,
            height: 1.35,
            color: tokens.secondaryLabel,
          ),
        ),
      ),
      child: builder(ctx),
    ),
  );
}
