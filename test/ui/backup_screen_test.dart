import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/backup/backup_service.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/state/backup_providers.dart';
import 'package:tg_music/ui/screens/backup_screen.dart';

class _FakeFiles implements BackupFiles {
  Uint8List? toOpen;
  String? saveReply;
  String? savedName;
  Uint8List? savedBytes;
  int opens = 0;

  @override
  Future<Uint8List?> open() async {
    opens++;
    return toOpen;
  }

  @override
  Future<String?> save(String suggestedName, Uint8List bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
    return saveReply;
  }
}

class _FakeService implements BackupService {
  _FakeService({this.inspectError, this.applied = const BackupSummary()});

  final FormatException? inspectError;
  final BackupSummary applied;
  int builds = 0;
  int restores = 0;

  @override
  LibraryRepository get repo => throw UnimplementedError();

  @override
  SharedPreferences get prefs => throw UnimplementedError();

  @override
  Future<Uint8List> buildBackup() async {
    builds++;
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  Future<BackupSummary> inspect(Uint8List bytes) async {
    if (inspectError != null) throw inspectError!;
    return const BackupSummary(
      playlists: 3,
      plays: 1204,
      favorites: 18,
      settings: 42,
    );
  }

  @override
  Future<BackupSummary> restore(Uint8List bytes) async {
    restores++;
    return applied;
  }

  @override
  String suggestedFileName() => 'tg-music-backup-2026-10-14.tgmbackup';
}

Future<void> _pump(
  WidgetTester tester, {
  required _FakeFiles files,
  required _FakeService service,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        backupFilesProvider.overrideWithValue(files),
        backupServiceProvider.overrideWithValue(service),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: const BackupScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('cancelled save and open do nothing', (tester) async {
    final files = _FakeFiles();
    final service = _FakeService();
    await _pump(tester, files: files, service: service);

    await tester.tap(find.text('Save a backup file'));
    await tester.pumpAndSettle();
    expect(service.builds, 1);
    expect(files.savedName, 'tg-music-backup-2026-10-14.tgmbackup');
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();
    expect(files.opens, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.restores, 0);
  });

  testWidgets('a saved backup shows a snackbar with the file name', (
    tester,
  ) async {
    final files = _FakeFiles()..saveReply = 'my-backup.tgmbackup';
    await _pump(tester, files: files, service: _FakeService());
    await tester.tap(find.text('Save a backup file'));
    await tester.pumpAndSettle();
    expect(find.text('Backup saved: my-backup.tgmbackup'), findsOneWidget);
    expect(files.savedBytes, [1, 2, 3]);
  });

  testWidgets('an invalid file is rejected with its message', (tester) async {
    final files = _FakeFiles()..toOpen = Uint8List(4);
    final service = _FakeService(
      inspectError: const FormatException('This is not a TG Music backup'),
    );
    await _pump(tester, files: files, service: service);
    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();
    expect(find.text('This is not a TG Music backup'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(service.restores, 0);
  });

  testWidgets('cancelling the confirmation does not restore', (tester) async {
    final files = _FakeFiles()..toOpen = Uint8List(4);
    final service = _FakeService();
    await _pump(tester, files: files, service: service);
    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();
    expect(find.text('Restore this backup?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.restores, 0);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('confirm shows counts, restores, then offers a restart', (
    tester,
  ) async {
    final files = _FakeFiles()..toOpen = Uint8List(4);
    final service = _FakeService(
      applied: const BackupSummary(favorites: 16, skippedFavorites: 2),
    );
    await _pump(tester, files: files, service: service);
    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();

    expect(find.text('Restore this backup?'), findsOneWidget);
    expect(
      find.text('3 playlists, 1,204 plays, 18 favorites, 42 settings'),
      findsOneWidget,
    );
    expect(
      find.text(
        'This replaces your current playlists, play history, favorites '
        'and settings.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();

    expect(service.restores, 1);
    expect(find.text('Backup restored'), findsOneWidget);
    expect(
      find.textContaining("2 songs weren't in your library yet"),
      findsOneWidget,
    );
    expect(
      find.text('Some settings apply the next time you open the app.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, 'Close now'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Restart later'), findsOneWidget);
    await tester.tap(find.text('Restart later'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('no skipped sentence when every favorite matched', (
    tester,
  ) async {
    final files = _FakeFiles()..toOpen = Uint8List(4);
    await _pump(tester, files: files, service: _FakeService());
    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();
    expect(find.text('Backup restored'), findsOneWidget);
    expect(find.textContaining("weren't in your library"), findsNothing);
  });

  testWidgets('no overflow at 360 dp and text scale 1.3', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final files = _FakeFiles()..toOpen = Uint8List(4);
    await _pump(
      tester,
      files: files,
      service: _FakeService(
        applied: const BackupSummary(skippedFavorites: 1204),
      ),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Restore from a backup file'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Backup restored'), findsOneWidget);
  });

  test('counts label groups thousands and uses singulars', () {
    expect(
      backupCountsLabel(
        const BackupSummary(
          playlists: 1,
          plays: 1000000,
          favorites: 1,
          settings: 0,
        ),
      ),
      '1 playlist, 1,000,000 plays, 1 favorite, 0 settings',
    );
  });
}
