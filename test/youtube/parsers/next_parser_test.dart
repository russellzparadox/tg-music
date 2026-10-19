import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/youtube/innertube/parsers/next_parser.dart';

import '../fixture_loader.dart';

void main() {
  group('parseNext', () {
    test('watch-next queue: songs in order with continuation', () {
      final radio = parseNext(loadYtFixture('next_radio.json'));

      // The wrapper-wrapped row is kept; the automix preview is not a song.
      expect(radio.songs.map((s) => s.videoId), [
        'Kx9bT2mQe7A',
        'p3Lw8QzVn0E',
        'Zq1rH6vNs2M',
      ]);

      final seed = radio.songs[0];
      expect(seed.title, 'Midnight Drive');
      expect(seed.artists.single.name, 'Lena Vale');
      expect(seed.album?.name, 'Night Lines');
      expect(seed.durationMs, 225000);
      expect(seed.explicit, isTrue);
      expect(
        seed.thumbnail,
        'https://i.ytimg.com/vi/Kx9bT2mQe7A/sddefault.jpg',
      );

      final second = radio.songs[1];
      expect(second.artists.single.name, 'Lena Vale');
      expect(second.album, isNull);
      expect(second.durationMs, 242000);

      final wrapped = radio.songs[2];
      expect(wrapped.title, 'Glass Tide');
      expect(wrapped.artists.single.name, 'Harbor Kids');
      expect(wrapped.durationMs, 211000);

      expect(radio.continuation, 'CAEaF0VnaFZYZXJoZ0FBPT0%3D');
    });

    test('continuation page: songs and next token', () {
      final radio = parseNext(loadYtFixture('next_continuation.json'));

      expect(radio.songs.map((s) => s.title), ['Harbor Lights', 'Low Tide']);

      final lights = radio.songs[0];
      expect(lights.artists.single.name, 'Harbor Kids');
      expect(lights.album?.name, 'Harbor Lights EP');
      expect(lights.album?.browseId, 'MPREb_Hl2Ep0Qa9Zc');
      expect(lights.durationMs, 178000);

      expect(radio.songs[1].durationMs, 260000);
      expect(radio.continuation, 'CAEaF0VnaFZYZXJoZ0FBPT0%3D2');
    });

    test('missing root gives an empty radio and never throws', () {
      final radio = parseNext(<String, dynamic>{'contents': 'nope'});
      expect(radio.songs, isEmpty);
      expect(radio.continuation, isNull);
      expect(parseNext(null).songs, isEmpty);
    });

    test('rows without a video id or title are skipped', () {
      final radio = parseNext({
        'contents': {
          'singleColumnMusicWatchNextResultsRenderer': {
            'tabbedRenderer': {
              'watchNextTabbedResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'musicQueueRenderer': {
                          'content': {
                            'playlistPanelRenderer': {
                              'contents': [
                                {
                                  'playlistPanelVideoRenderer': {
                                    'title': {
                                      'runs': [
                                        {'text': 'No id'},
                                      ],
                                    },
                                  },
                                },
                                {
                                  'playlistPanelVideoRenderer': {
                                    'navigationEndpoint': {
                                      'watchEndpoint': {
                                        'videoId': 'Ab0Cd1Ef2Gh',
                                      },
                                    },
                                  },
                                },
                                {
                                  'playlistPanelVideoRenderer': {
                                    'title': {
                                      'runs': [
                                        {'text': 'Kept'},
                                      ],
                                    },
                                    'navigationEndpoint': {
                                      'watchEndpoint': {
                                        'videoId': 'Ij3Kl4Mn5Op',
                                      },
                                    },
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                ],
              },
            },
          },
        },
      });
      expect(radio.songs.map((s) => s.videoId), ['Ij3Kl4Mn5Op']);
      expect(radio.continuation, isNull);
    });
  });
}
