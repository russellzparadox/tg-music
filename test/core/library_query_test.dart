import 'package:flutter_test/flutter_test.dart';
import 'package:tg_music/core/models/library_query.dart';

void main() {
  test('equal queries are == and share a hashCode', () {
    const a = LibraryQuery(search: 'rock', genre: 'Rock', year: 1999);
    const b = LibraryQuery(search: 'rock', genre: 'Rock', year: 1999);

    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect({a: 1}[b], 1);
  });

  test('a different sort is not equal', () {
    const a = LibraryQuery(sort: TrackSort.title);
    const b = LibraryQuery(sort: TrackSort.artist);

    expect(a == b, isFalse);
  });
}
