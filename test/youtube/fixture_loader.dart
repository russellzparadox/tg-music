import 'dart:convert';
import 'dart:io';

/// Decoded JSON from test/fixtures/youtube/[name]. Tests run from the package
/// root, so the path is relative to it.
Object? loadYtFixture(String name) {
  final file = File('test/fixtures/youtube/$name');
  return jsonDecode(file.readAsStringSync());
}
