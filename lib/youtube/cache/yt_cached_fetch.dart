import '../../core/diagnostics.dart';
import '../innertube/innertube_client.dart';
import 'yt_cache_store.dart';

/// Longest a cache read or write may take before the page moves on without it.
const ytCacheTimeout = Duration(seconds: 5);

/// Longest a page fetch may take in total (the InnerTube client has its own,
/// shorter timeouts; this one covers retries and anything else in the way).
const ytFetchDeadline = Duration(seconds: 25);

/// [future], or a network [YtException] once [limit] has passed.
Future<T> ytWithDeadline<T>(
  Future<T> future, [
  Duration limit = ytFetchDeadline,
]) => future.timeout(
  limit,
  onTimeout: () =>
      throw const YtException(YtMessages.timeout, network: true, retryable: true),
);

/// What a YouTube Music page shows: the data (from the cache first, then the
/// fresh answer), and whether the network failed.
class YtCachedView<T> {
  const YtCachedView({
    this.data,
    this.updatedAt,
    this.error,
    this.fresh = false,
  });

  /// The page to show, or null when there is neither cache nor answer.
  final T? data;

  /// When [data] was saved or fetched.
  final DateTime? updatedAt;

  /// The fetch error, when the fresh answer did not arrive.
  final Object? error;

  /// True once the fresh answer is in (not just the cache).
  final bool fresh;

  /// Shown as "Offline": cached data is on screen and the network failed.
  bool get offline => data != null && error is YtException && (error as YtException).network;

  @override
  bool operator ==(Object other) =>
      other is YtCachedView<T> &&
      other.data == data &&
      other.updatedAt == updatedAt &&
      other.error == error &&
      other.fresh == fresh;

  @override
  int get hashCode => Object.hash(data, updatedAt, error, fresh);
}

/// Emits the cached page first (when there is one), then the fresh answer.
/// A failed fetch emits the cache again with the error, so the page never goes
/// blank because of the network. An empty answer never replaces a cached page
/// ([isEmpty]). Every cache call and the fetch are time-limited, so the stream
/// always emits something: data, or an error. Cache failures are logged and
/// ignored. The fresh answer is shown before it is saved.
Stream<YtCachedView<T>> ytCachedPage<T>({
  required YtCacheStore? cache,
  required String key,
  required T? Function(String json) decode,
  required String Function(T value) encode,
  required Future<T> Function() fetch,
  bool Function(T value)? isEmpty,
}) async* {
  T? cached;
  DateTime? cachedAt;
  if (cache != null) {
    try {
      final entry = await cache.read(key).timeout(ytCacheTimeout);
      if (entry != null) {
        cached = decode(entry.json);
        cachedAt = entry.updatedAt;
      }
    } catch (e) {
      Diagnostics.log('yt', 'cache: could not read $key (${e.runtimeType})');
      cached = null;
    }
  }
  if (cached != null) {
    yield YtCachedView<T>(data: cached, updatedAt: cachedAt);
  }

  final T fresh;
  try {
    fresh = await ytWithDeadline(fetch());
  } catch (e) {
    if (e is! YtException) {
      Diagnostics.log('yt', 'page $key failed (${e.runtimeType})');
    }
    yield YtCachedView<T>(data: cached, updatedAt: cachedAt, error: e);
    return;
  }

  final empty = isEmpty?.call(fresh) ?? false;
  if (cached != null && empty) {
    Diagnostics.log('yt', 'cache: kept $key, the answer was empty');
    yield YtCachedView<T>(data: cached, updatedAt: cachedAt, fresh: true);
    return;
  }
  yield YtCachedView<T>(data: fresh, updatedAt: DateTime.now(), fresh: true);

  if (cache != null && !empty) {
    try {
      await cache.write(key, encode(fresh)).timeout(ytCacheTimeout);
    } catch (e) {
      Diagnostics.log('yt', 'cache: could not save $key (${e.runtimeType})');
    }
  }
}
