import 'dart:convert';
import 'dart:io' show Directory, gzip;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tg_music/backup/backup_service.dart';
import 'package:tg_music/data/library_repository.dart';
import 'package:tg_music/youtube/auth/yt_session.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('yt_cookie_backup');
  });
  tearDown(() => tmp.delete(recursive: true));

  test('the sign-in cookie key is the one the backup excludes', () {
    expect(ytCookieKey, 'yt_auth_cookie');
  });

  test('a backup never contains the sign-in cookie, but keeps other settings',
      () async {
    SharedPreferences.setMockInitialValues({
      ytCookieKey: 'SAPISID=TOPSECRET123; LOGIN=1',
      'yt_music_enabled': true,
      'yt_sync_likes': false,
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = await LibraryRepository.open(
      path: p.join(tmp.path, 'export.db'),
    );
    addTearDown(repo.close);

    final bytes = await BackupService(repo, prefs).buildBackup();
    final text = utf8.decode(gzip.decode(bytes));

    expect(text, isNot(contains('TOPSECRET123')));
    expect(text, isNot(contains(ytCookieKey)));
    final doc = jsonDecode(text) as Map<String, dynamic>;
    final exported = doc['prefs'] as Map<String, dynamic>;
    expect(exported.containsKey('yt_music_enabled'), isTrue);
    expect(exported.containsKey('yt_sync_likes'), isTrue);
  });

  test('restore never writes a sign-in cookie that a file carries', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = await LibraryRepository.open(
      path: p.join(tmp.path, 'restore.db'),
    );
    addTearDown(repo.close);

    final doc = <String, Object?>{
      'format': 'tg_music_backup',
      'version': 1,
      'schema': 3,
      'prefs': {
        ytCookieKey: {'t': 'string', 'v': 'SAPISID=FROMFILE'},
        'yt_music_enabled': {'t': 'bool', 'v': false},
      },
    };
    final bytes = Uint8List.fromList(
      gzip.encode(utf8.encode(jsonEncode(doc))),
    );
    await BackupService(repo, prefs).restore(bytes);

    expect(prefs.getString(ytCookieKey), isNull);
    expect(prefs.getBool('yt_music_enabled'), isFalse);
  });
}
