import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/state/providers.dart';
import 'package:tg_music/ui/theme/app_theme.dart';
import 'package:tg_music/ui/widgets/track_tile.dart';

void main() {
  testWidgets('TrackTile shows the track title and artist', (tester) async {
    final track = Track(
      id: '1_2',
      chatId: 1,
      messageId: 2,
      fileId: 3,
      remoteUniqueId: 'remote-1',
      title: 'Fake Song',
      artist: 'Fake Artist',
      album: 'Fake Album',
      duration: const Duration(minutes: 3, seconds: 5),
      fileSize: 1024,
      mimeType: 'audio/mpeg',
      fileName: 'fake.mp3',
      dateAdded: DateTime(2024),
    );

    await tester.pumpWidget(
      ProviderScope(
        // No TDLib in tests: the cover thumbnail lookup resolves to nothing.
        overrides: [thumbProvider.overrideWith((ref, id) async => null)],
        child: MaterialApp(
          theme:
              AppTheme.build(ColorScheme.fromSeed(seedColor: AppTheme.seed)),
          home: Scaffold(body: TrackTile(track: track)),
        ),
      ),
    );

    expect(find.text('Fake Song'), findsOneWidget);
    expect(find.text('Fake Artist · Fake Album'), findsOneWidget);
    // The default row no longer shows the duration (only selection mode does).
    expect(find.text('3:05'), findsNothing);
  });
}
