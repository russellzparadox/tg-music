import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tg_music/youtube/innertube/innertube_client.dart';
import 'package:tg_music/youtube/innertube/music_api.dart';
import 'package:tg_music/youtube/models.dart';

/// A client for a fake API's `super` call. Every request fails at once, so a
/// fake that forgets to override a call cannot reach the network.
InnertubeClient offlineInnertubeClient() => InnertubeClient(
  httpClient: MockClient(
    (_) async => throw http.ClientException('tests have no network'),
  ),
  retryDelay: Duration.zero,
  sleep: (_) async {},
);

/// A YouTube Music API for widget tests, without the network. Home, search and
/// radio return empty results. Any other call throws (through [Fake]), so a
/// test that needs real data must fake that call itself.
class FakeYtMusicApi extends Fake implements YtMusicApi {
  @override
  Future<YtHomeFeed> browseHome() async => YtHomeFeed.empty;

  @override
  Future<YtSearchResult> search(
    String query, {
    YtSearchFilter filter = YtSearchFilter.all,
  }) async => YtSearchResult.empty;

  @override
  Future<List<String>> searchSuggestions(String query) async => const [];

  @override
  Future<YtRadio> next(String videoId, {String? playlistId}) async =>
      YtRadio.empty;
}
