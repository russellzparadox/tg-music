import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/track.dart';
import 'package:tg_music/player/automix.dart';
import 'package:tg_music/player/next_track_picker.dart';

MixAnalysis an({num bpm = 120, int key = 0}) => MixAnalysis(
  bpm: bpm,
  bpmConfidence: 0.9,
  beatMs: 60000 / bpm,
  firstBeatMs: 0,
  startMs: 0,
  endMs: 200000,
  introEndMs: 8000,
  outroStartMs: 160000,
  loudnessDb: -14,
  durationMs: 200000,
  keyIndex: key,
  keyConfidence: 0.8,
);

void main() {
  late File file;
  late Track cur;
  setUpAll(() {
    file = File(
      '${Directory.systemTemp.path}/tg_picker_${DateTime.now().microsecondsSinceEpoch}.mp3',
    )..writeAsBytesSync(List<int>.filled(64, 0));
  });
  tearDownAll(() {
    if (file.existsSync()) file.deleteSync();
  });

  Track t(
    String id, {
    String? path,
    DateTime? last,
    bool fav = false,
    String artist = 'A',
  }) => Track(
    id: id,
    chatId: 1,
    messageId: int.parse(id),
    fileId: 1,
    remoteUniqueId: id,
    title: id,
    artist: artist,
    duration: const Duration(minutes: 3),
    fileSize: 0,
    mimeType: 'audio/mpeg',
    fileName: '$id.mp3',
    localPath: path ?? file.path,
    dateAdded: DateTime(2024),
    lastPlayed: last,
    favorite: fav,
  );

  setUp(() => cur = t('1'));

  NextTrackPicker picker(List<(Track, MixAnalysis)> c) =>
      NextTrackPicker(source: () async => c, rng: Random(1));

  test('picks the best transition', () async {
    final p = picker([
      (t('2'), an(bpm: 150, key: 1)),
      (t('3'), an(bpm: 121, key: 7)),
      (t('4'), an(bpm: 90, key: 5)),
      (t('1'), an()),
    ]);
    final pick = await p.pick(current: cur, currentAnalysis: an());
    expect(pick?.id, '3');
  });

  test('skips unusable, recently played and excluded songs', () async {
    final now = DateTime.now();
    final p = picker([
      (t('2', path: '/nonexistent.mp3'), an()),
      (t('3', last: now.subtract(const Duration(minutes: 30))), an()),
      (t('4'), an(bpm: 150)),
      (t('5', last: now.subtract(const Duration(hours: 3))), an(bpm: 150)),
      (t('6'), an(bpm: 150)),
    ]);
    expect(
      (await p.pick(current: cur, currentAnalysis: an()))?.id,
      anyOf('4', '5', '6'),
    );
    final onlyTwo = await p.pick(
      current: cur,
      currentAnalysis: an(),
      exclude: {'4'},
    );
    expect(onlyTwo?.id, isNot('4'));
    final tooFew = await p.pick(
      current: cur,
      currentAnalysis: an(),
      exclude: {'4', '5'},
    );
    expect(tooFew, isNull); // fewer than 3 qualify: follow the queue
  });

  test('small library or empty source follows the queue', () async {
    expect(await picker([]).pick(current: cur, currentAnalysis: an()), isNull);
    expect(
      await picker([(t('2'), an()), (t('3'), an())])
          .pick(current: cur, currentAnalysis: an()),
      isNull,
    );
  });

  test('the style is read at every pick (AM-24)', () async {
    var style = MixStyle.smooth;
    var reads = 0;
    final p = NextTrackPicker(
      source: () async => [
        (t('2'), an(bpm: 150, key: 1)),
        (t('3'), an(bpm: 121, key: 7)),
        (t('4'), an(bpm: 90, key: 5)),
      ],
      rng: Random(1),
      style: () {
        reads++;
        return style;
      },
    );
    expect(await p.pick(current: cur, currentAnalysis: an()), isNotNull);
    style = MixStyle.dj;
    expect(await p.pick(current: cur, currentAnalysis: an()), isNotNull);
    expect(reads, 2);
  });

  test('bonuses stay small: a much better mix still wins', () async {
    final p = picker([
      (t('2', fav: true, artist: 'A'), an(bpm: 150, key: 1)),
      (t('3'), an(bpm: 121, key: 7)),
      (t('4'), an(bpm: 150, key: 1)),
    ]);
    final cur2 = t('1', artist: 'A');
    expect((await p.pick(current: cur2, currentAnalysis: an()))?.id, '3');
  });
}
