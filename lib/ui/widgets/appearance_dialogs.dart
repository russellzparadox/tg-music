import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/appearance_providers.dart';
import 'oneui_dialog.dart';

/// Display name of a player background style, as shown in Settings.
String playerBackgroundLabel(PlayerBackgroundStyle style) => switch (style) {
  PlayerBackgroundStyle.standard => 'Default',
  PlayerBackgroundStyle.gradient => 'Gradient',
  PlayerBackgroundStyle.blur => 'Blur',
  PlayerBackgroundStyle.solid => 'Solid',
};

/// One-line explanation under each style in the picker.
String playerBackgroundDescription(PlayerBackgroundStyle style) =>
    switch (style) {
      PlayerBackgroundStyle.standard => 'Soft tint from your theme',
      PlayerBackgroundStyle.gradient => 'Colors from the album cover',
      PlayerBackgroundStyle.blur => 'Blurred album cover',
      PlayerBackgroundStyle.solid => 'One flat colour from the album cover',
    };

/// Picks the Now Playing background. Selecting a row saves it and closes the
/// dialog; Now Playing follows the provider live.
Future<void> showPlayerBackgroundDialog(BuildContext context, WidgetRef ref) {
  return showAppDialog<void>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, dialogRef, _) {
        final current = dialogRef.watch(playerBackgroundProvider);
        void pick(PlayerBackgroundStyle? style) {
          if (style != null) {
            ref.read(playerBackgroundProvider.notifier).set(style);
          }
          Navigator.of(ctx).pop();
        }

        return SimpleDialog(
          title: const Text('Player background'),
          contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 16),
          children: [
            RadioGroup<PlayerBackgroundStyle>(
              groupValue: current,
              onChanged: pick,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final style in PlayerBackgroundStyle.values)
                    RadioListTile<PlayerBackgroundStyle>(
                      value: style,
                      title: Text(playerBackgroundLabel(style)),
                      subtitle: Text(playerBackgroundDescription(style)),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}
