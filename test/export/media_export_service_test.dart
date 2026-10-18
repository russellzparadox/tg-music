import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/data/export_dao.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/export/lyrics_tagger.dart';
import 'package:tg_music/export/media_export_service.dart';
import 'package:tg_music/lyrics/lrc_parser.dart';
import 'package:tg_music/telegram/download_service.dart';

const _channelName = 'com.amirhosin.tg_music/media_export';

/// Stands in for the real downloader: a missing track gets a local file.
class _FakeDownloads extends Fake implements DownloadService {
  _FakeDownloads(this.dir);
  final Directory dir;
  final ensured = <String>[];

  @override
  Future<Track> ensureLocal(Track track, {int priority = 32}) async {
    ensured.add(track.id);
    final f = File('${dir.path}/${track.id}.mp3')..writeAsBytesSync([1, 2, 3]);
    return track.copyWith(localPath: f.path);
  }
}

Track _track(
  int messageId, {
  String title = 'Song',
  String artist = 'Artist',
  String? localPath,
}) => Track(
  id: Track.makeId(1, messageId),
  chatId: 1,
  messageId: messageId,
  fileId: messageId,
  remoteUniqueId: 'r$messageId',
  title: title,
  artist: artist,
  duration: const Duration(minutes: 3),
  fileSize: 3,
  mimeType: 'audio/mpeg',
  fileName: 'f$messageId.mp3',
  localPath: localPath,
  dateAdded: DateTime(2024),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sanitizeFileName', () {
    test('replaces reserved characters', () {
      expect(sanitizeFileName('AC/DC'), 'AC_DC');
      expect(sanitizeFileName('a:b*c?d"e<f>g|h\\i'), 'a_b_c_d_e_f_g_h_i');
    });

    test('replaces control characters and collapses whitespace', () {
      expect(
        sanitizeFileName('  one\u0001   two\t three  '),
        'one_ two_ three',
      );
    });

    test('strips trailing dots and spaces', () {
      expect(sanitizeFileName('Title...'), 'Title');
      expect(sanitizeFileName('Title . '), 'Title');
    });

    test('caps length at 80 characters', () {
      expect(sanitizeFileName('x' * 200).length, 80);
    });

    test('falls back when nothing is left', () {
      expect(sanitizeFileName('   '), 'Untitled');
      expect(
        sanitizeFileName('...', fallback: 'Unknown artist'),
        'Unknown artist',
      );
    });
  });

  group('MediaExportService', () {
    late LibraryRepository repo;
    late ExportDao dao;
    late Directory dir;
    late List<MethodCall> calls;
    late Object? Function(MethodCall call) handler;
    late _FakeDownloads downloads;
    late MediaExportService service;
    var copyExists = true; // what the 'exists' check answers
    var existsThrows = false;
    const channel = MethodChannel(_channelName);

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      repo = await LibraryRepository.open(path: inMemoryDatabasePath);
      dao = ExportDao(repo);
      dir = Directory.systemTemp.createTempSync('export_test');
      calls = [];
      copyExists = true;
      existsThrows = false;
      handler = (call) => {
        'uri': 'content://media/${calls.length}',
        'existing': false,
      };
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'exportAudio') return handler(call);
            if (call.method == 'exists') {
              if (existsThrows) {
                throw PlatformException(code: 'EXISTS_FAILED', message: 'boom');
              }
              return copyExists;
            }
            return null;
          });
      downloads = _FakeDownloads(dir);
      service = MediaExportService(downloads, dao);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await repo.close();
      dir.deleteSync(recursive: true);
    });

    String fileFor(int id) {
      final f = File('${dir.path}/$id.mp3')..writeAsBytesSync([1]);
      return f.path;
    }

    Future<List<ExportProgress>> run(
      List<Track> tracks, {
      bool downloadMissing = false,
    }) =>
        service.exportTracks(tracks, downloadMissing: downloadMissing).toList();

    test('saves downloaded tracks into Music/TG Music/<artist>', () async {
      final events = await run([
        _track(1, title: 'AC/DC Song', artist: 'AC/DC', localPath: fileFor(1)),
      ]);

      final call = calls.singleWhere((c) => c.method == 'exportAudio');
      final args = call.arguments as Map;
      expect(args['displayName'], 'AC_DC Song.mp3');
      expect(args['relativeDir'], 'Music/TG Music/AC_DC');
      expect(args['mimeType'], 'audio/mpeg');
      expect(args['durationMs'], 180000);
      expect(await dao.isExported('1_1'), isTrue);

      expect(events.last.finished, isTrue);
      expect(events.last.saved, 1);
    });

    test(
      'writes lyrics into a temporary copy and leaves the download alone',
      () async {
        final frame = [0xFF, 0xFB, 0x90, 0x00, ...List.filled(413, 0)];
        final original = File('${dir.path}/orig.mp3')..writeAsBytesSync(frame);
        service = MediaExportService(
          downloads,
          dao,
          lyricsFor: (t, {required allowNetwork}) async =>
              TagLyrics(lines: parseLrc('[00:01.00]hi')),
        );
        String? sentPath;
        List<int>? sentBytes;
        handler = (call) {
          sentPath = (call.arguments as Map)['sourcePath'] as String;
          sentBytes = File(sentPath!).readAsBytesSync();
          return {'uri': 'content://media/1', 'existing': false};
        };

        await run([_track(1, localPath: original.path)]);

        expect(sentPath, isNot(original.path));
        expect(String.fromCharCodes(sentBytes!.sublist(0, 3)), 'ID3');
        expect(original.readAsBytesSync(), frame);
        expect(File(sentPath!).existsSync(), isFalse);
        expect(Directory(File(sentPath!).parent.path).existsSync(), isFalse);
      },
    );

    test('a failing lyrics lookup still exports the original file', () async {
      final original = File('${dir.path}/orig.mp3')..writeAsBytesSync([1, 2]);
      service = MediaExportService(
        downloads,
        dao,
        lyricsFor: (t, {required allowNetwork}) async => throw StateError('x'),
      );
      final events = await run([_track(1, localPath: original.path)]);
      final args =
          calls.singleWhere((c) => c.method == 'exportAudio').arguments as Map;
      expect(args['sourcePath'], original.path);
      expect(events.last.saved, 1);
    });

    test('appends (2) when another track already owns the same path', () async {
      await run([
        _track(1, localPath: fileFor(1)),
        _track(2, localPath: fileFor(2)),
      ]);

      final names = calls
          .where((c) => c.method == 'exportAudio')
          .map((c) => (c.arguments as Map)['displayName'])
          .toList();
      expect(names, ['Song.mp3', 'Song (2).mp3']);
    });

    test('skips tracks that were already exported', () async {
      await dao.put(
        '1_1',
        'content://media/old',
        'Music/TG Music/Artist/Song.mp3',
      );
      final events = await run([_track(1, localPath: fileFor(1))]);

      expect(calls.where((c) => c.method == 'exportAudio'), isEmpty);
      expect(events.last.skipped, 1);
      expect(events.last.saved, 0);
    });

    test('exports again when the saved copy was deleted', () async {
      await dao.put(
        '1_1',
        'content://media/old',
        'Music/TG Music/Artist/Song.mp3',
      );
      copyExists = false;
      final events = await run([_track(1, localPath: fileFor(1))]);

      expect(calls.where((c) => c.method == 'exportAudio'), hasLength(1));
      expect(events.last.saved, 1);
      expect(events.last.skipped, 0);
      final uri = (await dao.exportedUris(['1_1']))['1_1'];
      expect(uri, isNot('content://media/old'));
    });

    test('exports again when checking the saved copy throws', () async {
      await dao.put(
        '1_1',
        'content://media/old',
        'Music/TG Music/Artist/Song.mp3',
      );
      existsThrows = true;
      final events = await run([_track(1, localPath: fileFor(1))]);

      expect(calls.where((c) => c.method == 'exportAudio'), hasLength(1));
      expect(events.last.saved, 1);
    });

    test('skips non-downloaded tracks when downloadMissing is false', () async {
      final events = await run([_track(1)]);

      expect(downloads.ensured, isEmpty);
      expect(calls.where((c) => c.method == 'exportAudio'), isEmpty);
      expect(events.last.skipped, 1);
    });

    test(
      'downloads missing tracks first when downloadMissing is true',
      () async {
        final events = await run([_track(1)], downloadMissing: true);

        expect(downloads.ensured, ['1_1']);
        expect(calls.where((c) => c.method == 'exportAudio'), hasLength(1));
        expect(events.last.saved, 1);
        expect(await dao.isExported('1_1'), isTrue);
      },
    );

    test('counts a failed file and keeps going with the batch', () async {
      var n = 0;
      handler = (call) {
        n++;
        if (n == 1) {
          throw PlatformException(code: 'EXPORT_FAILED', message: 'disk full');
        }
        return {'uri': 'content://media/$n', 'existing': false};
      };
      final events = await run([
        _track(1, localPath: fileFor(1)),
        _track(2, title: 'Second', localPath: fileFor(2)),
      ]);

      expect(events.last.failed, 1);
      expect(events.last.saved, 1);
      expect(events.last.done, 2);
      expect(await dao.isExported('1_1'), isFalse);
      expect(await dao.isExported('1_2'), isTrue);
    });

    test(
      'progress reports each track before it is saved and ends finished',
      () async {
        final events = await run([
          _track(1, localPath: fileFor(1)),
          _track(2, title: 'Second', localPath: fileFor(2)),
        ]);

        expect(events.map((e) => e.currentTitle).take(2), ['Song', 'Second']);
        expect(events.where((e) => e.finished), hasLength(1));
        expect(events.last.finished, isTrue);
        expect(events.last.total, 2);
        expect(events.last.done, 2);
      },
    );

    test('ensurePermission is granted off Android', () async {
      expect(await service.ensurePermission(), isTrue);
    });
  });
}
