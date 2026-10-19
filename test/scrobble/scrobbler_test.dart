import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/player_service.dart';
import 'package:tg_music/scrobble/lastfm_settings.dart';
import 'package:tg_music/scrobble/scrobble_models.dart';
import 'package:tg_music/scrobble/scrobbler.dart';

Track _track({
  String id = '1_1',
  String title = 'Song',
  String artist = 'Artist',
}) => Track(
  id: id,
  chatId: 1,
  messageId: 1,
  fileId: 1,
  remoteUniqueId: 'r$id',
  title: title,
  artist: artist,
  album: 'Album',
  duration: const Duration(minutes: 3),
  fileSize: 1,
  mimeType: 'audio/mpeg',
  fileName: 'a.mp3',
  dateAdded: DateTime(2024),
);

final Map<String, Object> _connected = {
  'lastfm.sessionKey': 'sk1',
  'lastfm.username': 'bob',
  'lastfm.apiKey': 'key123',
  'lastfm.apiSecret': 'sec',
};

/// Lets queued stream events and mock HTTP calls run.
Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Records each request's form fields and answers with [reply].
class _Server {
  _Server(this.reply);

  final http.Response Function(Map<String, String> fields) reply;
  final List<Map<String, String>> calls = [];
  bool offline = false;

  http.Client get client => MockClient((req) async {
    final fields = Uri.splitQueryString(req.body);
    calls.add(fields);
    if (offline) throw http.ClientException('offline');
    return reply(fields);
  });
}

http.Response _ok(Map<String, String> _) =>
    http.Response('{"scrobbles":{}}', 200);

void main() {
  late DateTime now;
  late StreamController<PlayerSnapshot> snaps;
  late StreamController<void> favs;
  late List<LastfmScrobbler> made;

  setUp(() {
    now = DateTime.utc(2026, 1, 1, 12);
    snaps = StreamController<PlayerSnapshot>.broadcast();
    favs = StreamController<void>.broadcast();
    made = [];
  });

  tearDown(() async {
    for (final s in made) {
      await s.dispose();
    }
    await snaps.close();
    await favs.close();
  });

  LastfmScrobbler build(
    SharedPreferences prefs,
    _Server server, {
    Future<List<Track>> Function()? liked,
  }) {
    final s = LastfmScrobbler(
      snapshots: snaps.stream,
      favoriteChanges: favs.stream,
      likedTracks: liked ?? () async => const [],
      prefs: prefs,
      httpClient: server.client,
      clock: () => now,
    );
    made.add(s);
    return s;
  }

  PlayerSnapshot playing(Track t, Duration pos) => PlayerSnapshot(
    queue: [t],
    index: 0,
    playing: true,
    position: pos,
    duration: t.duration,
  );

  /// Plays [t] for 100 real seconds so the listen counts.
  Future<void> playLongEnough(Track t) async {
    snaps.add(playing(t, Duration.zero));
    await _settle();
    now = now.add(const Duration(seconds: 100));
    snaps.add(playing(t, const Duration(seconds: 100)));
    await _settle();
  }

  test('a finished listen is queued, then sent and removed', () async {
    SharedPreferences.setMockInitialValues(_connected);
    final prefs = await SharedPreferences.getInstance();
    final server = _Server(_ok)..offline = true;
    final s = build(prefs, server);
    s.start();
    await _settle();

    await playLongEnough(_track());
    expect(s.pending.value, 1);
    expect(LastfmSettings(prefs).loadScrobbles(), hasLength(1));

    // Back online: the queue goes out on the next flush.
    server.offline = false;
    await s.flush();
    expect(s.pending.value, 0);
    expect(LastfmSettings(prefs).loadScrobbles(), isEmpty);
    final scrobbleCalls = server.calls
        .where((c) => c['method'] == 'track.scrobble')
        .toList();
    expect(scrobbleCalls, isNotEmpty);
    expect(scrobbleCalls.last['artist[0]'], 'Artist');
    expect(scrobbleCalls.last['track[0]'], 'Song');
  });

  test('the offline queue survives a restart and goes out later', () async {
    SharedPreferences.setMockInitialValues(_connected);
    final prefs = await SharedPreferences.getInstance();
    await LastfmSettings(prefs).saveScrobbles(const [
      PendingScrobble(artist: 'A', title: 'One', timestamp: 1000),
      PendingScrobble(artist: 'A', title: 'Two', timestamp: 2000),
    ]);

    // Fresh scrobbler, as after a restart, with the network still down.
    final down = _Server(_ok)..offline = true;
    final first = build(prefs, down);
    await first.flush();
    expect(first.pending.value, 2);
    await first.dispose();
    made.clear();

    final up = _Server(_ok);
    final second = build(prefs, up);
    expect(second.pending.value, 2);
    await second.flush();
    expect(second.pending.value, 0);
    final sent = up.calls.single;
    expect(sent['method'], 'track.scrobble');
    expect(sent['track[1]'], 'Two');
    expect(sent['timestamp[0]'], '1000');
  });

  test('code 9 disconnects and drops the queue', () async {
    SharedPreferences.setMockInitialValues(_connected);
    final prefs = await SharedPreferences.getInstance();
    await LastfmSettings(prefs).saveScrobbles(const [
      PendingScrobble(artist: 'A', title: 'One', timestamp: 1000),
    ]);
    final server = _Server(
      (_) => http.Response('{"error":9,"message":"Invalid session key"}', 200),
    );
    final s = build(prefs, server);
    await s.flush();

    final settings = LastfmSettings(prefs);
    expect(settings.connected, isFalse);
    expect(settings.sessionKey, isNull);
    expect(settings.username, isNull);
    expect(settings.loadScrobbles(), isEmpty);
    expect(s.pending.value, 0);
  });

  test('loves follow the liked songs when Sync loves is on', () async {
    SharedPreferences.setMockInitialValues({
      ..._connected,
      'lastfm.syncLoves': true,
    });
    final prefs = await SharedPreferences.getInstance();
    var liked = <Track>[];
    final server = _Server(_ok);
    final s = build(prefs, server, liked: () async => liked);
    s.start(); // first check only records the baseline
    await _settle();
    expect(server.calls, isEmpty);

    liked = [_track()];
    favs.add(null);
    await _settle();
    expect(server.calls.map((c) => c['method']), contains('track.love'));
    final love = server.calls.firstWhere((c) => c['method'] == 'track.love');
    expect(love['artist'], 'Artist');
    expect(love['track'], 'Song');

    liked = [];
    favs.add(null);
    await _settle();
    expect(server.calls.map((c) => c['method']), contains('track.unlove'));
  });

  test('likes are not sent when Sync loves is off', () async {
    SharedPreferences.setMockInitialValues(_connected);
    final prefs = await SharedPreferences.getInstance();
    var liked = <Track>[];
    final server = _Server(_ok);
    final s = build(prefs, server, liked: () async => liked);
    s.start();
    await _settle();
    liked = [_track()];
    favs.add(null);
    await _settle();
    expect(server.calls.where((c) => c['method'] == 'track.love'), isEmpty);
  });
}
