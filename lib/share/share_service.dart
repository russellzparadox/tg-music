import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Link written under every share card. Change it here only.
const String appShareUrl =
    'https://github.com/russellzparadox/tg-music/releases/latest';

/// Opens the Android share sheet through ShareChannel.kt
/// (`com.amirhosin.tg_music/share`).
///
/// Files can only be shared from [shareDirectory] (the cache folder `share/`):
/// the native side refuses anything else. Where there is no native side
/// (widget tests, other platforms) every call answers false, so a missing
/// channel never throws.
class ShareService {
  ShareService({MethodChannel? channel, Future<String> Function()? tempDirPath})
    : _channel = channel ?? const MethodChannel(channelName),
      _tempDirPath = tempDirPath ?? _systemTempDir;

  static const channelName = 'com.amirhosin.tg_music/share';

  /// Folder under the app cache that holds shareable files.
  static const folderName = 'share';

  final MethodChannel _channel;
  final Future<String> Function() _tempDirPath;

  static Future<String> _systemTempDir() async =>
      (await getTemporaryDirectory()).path;

  /// `cache/share/`, created when missing. Write share cards and clips here
  /// before calling [shareFile].
  Future<Directory> shareDirectory() async {
    final dir = Directory(p.join(await _tempDirPath(), folderName));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Shares the file at [path] (must be inside [shareDirectory]) with an
  /// optional [text] caption. With [preferTelegram], the first installed
  /// Telegram app receives it directly; otherwise the system chooser opens.
  /// True when an app opened. Never throws.
  Future<bool> shareFile({
    required String path,
    required String mimeType,
    String? text,
    bool preferTelegram = false,
  }) => _invoke('shareFile', {
    'path': path,
    'mime': mimeType,
    'text': text,
    'preferTelegram': preferTelegram,
  });

  /// Shares plain [text]. True when an app opened. Never throws.
  Future<bool> shareText(String text, {bool preferTelegram = false}) =>
      _invoke('shareText', {'text': text, 'preferTelegram': preferTelegram});

  Future<bool> _invoke(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } catch (_) {
      // No native handler, or the native side refused the file.
      return false;
    }
  }
}

/// The app's share service. Override in tests to fake the channel.
final shareServiceProvider = Provider<ShareService>((ref) => ShareService());
