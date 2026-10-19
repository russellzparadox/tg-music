import '../../core/diagnostics.dart';
import '../innertube/innertube_client.dart';
import 'yt_cache_store.dart';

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
/// ([isEmpty]). Cache failures are logged and ignored.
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
      final entry = await cache.read(key);
      if (entry != null) {
        cached = decode(entry.json);
        cachedAt = entry.updatedAt;
      }
    } catch (e) {
      Diagnostics.log('yt', 'cache: could not read $key ($e)');
    }
  }
  if (cached != null) {
    yield YtCachedView<T>(data: cached, updatedAt: cachedAt);
  }

  try {
    final fresh = await fetch();
    if (cached != null && (isEmpty?.call(fresh) ?? false)) {
      Diagnostics.log('yt', 'cache: kept $key, the answer was empty');
      yield YtCachedView<T>(data: cached, updatedAt: cachedAt, fresh: true);
      return;
    }
    final now = DateTime.now();
    if (cache != null && !(isEmpty?.call(fresh) ?? false)) {
      try {
        await cache.write(key, encode(fresh));
      } catch (e) {
        Diagnostics.log('yt', 'cache: could not save $key ($e)');
      }
    }
    yield YtCachedView<T>(data: fresh, updatedAt: now, fresh: true);
  } catch (e) {
    if (e is! YtException) {
      Diagnostics.log('yt', 'page $key failed: $e');
    }
    yield YtCachedView<T>(
      data: cached,
      updatedAt: cachedAt,
      error: e,
    );
  }
}
