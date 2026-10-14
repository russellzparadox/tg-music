import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/appearance_providers.dart';

/// Display name of a player background style, as shown in Settings.
String playerBackgroundLabel(PlayerBackgroundStyle style) => switch (style) {
  PlayerBackgroundStyle.standard => 'Default',
  PlayerBackgroundStyle.gradient => 'Gradient',
  PlayerBackgroundStyle.blur => 'Blur',
};

/// Picks the Now Playing background. Stub: a plain list; saves on tap.
Future<void> showPlayerBackgroundDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Player background'),
      children: [
        for (final style in PlayerBackgroundStyle.values)
          SimpleDialogOption(
            onPressed: () {
              ref.read(playerBackgroundProvider.notifier).set(style);
              Navigator.of(ctx).pop();
            },
            child: Text(playerBackgroundLabel(style)),
          ),
      ],
    ),
  );
}
