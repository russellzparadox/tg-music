import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';
import '../telegram/download_service.dart';
import '../telegram/telegram_audio_source.dart';
import 'stereo_pan.dart';

/// The "Preview songs while swiping" setting (default on). When off, only the
/// visual preview happens.
class PreviewPrefs {
  PreviewPrefs._();
  static bool enabled = true;
}

/// Volume and pan law of the swipe preview. [dx] is the drag offset
/// normalized to -1..1 of the width (negative = dragging left = next track).
class SwipeMix {
  SwipeMix._();

  /// A drag past this share of the width starts the preview sound.
  static const double startThreshold = 0.08;

  /// The preview stops again below this share (hysteresis against flicker).
  static const double stopThreshold = 0.04;

  /// The preview must have played this long for a commit to continue from its
  /// position instead of the start of the track.
  static const Duration resumeAfter = Duration(seconds: 1);

  /// Progress 0..1 of a drag.
  static double progress(double dx) => dx.abs().clamp(0.0, 1.0).toDouble();

  /// Share of the main player's volume.
  static double mainVolume(double dx) => 1.0 - progress(dx);

  /// Volume of the preview player.
  static double previewVolume(double dx) => progress(dx);

  /// Balance of the preview player: it comes from the side opposite to the
  /// drag and moves to the centre as the drag completes. The main player is
  /// panned by the drag itself (balance = [dx]).
  static double previewPan(double dx) {
    if (dx == 0) return 0;
    final p = progress(dx);
    return (dx < 0 ? 1.0 : -1.0) * (1.0 - p);
  }
}

/// The sound half of a swipe preview, as the player service sees it. Faked in
/// tests.
abstract class PreviewVoice {
  /// Loads [track] and plays it from its start. Completes once playing.
  Future<void> start(Track track);

  /// How long the preview has been playing.
  Duration get position;

  Future<void> setVolume(double volume);

  /// Balance -1..1 (0 = centre).
  void setPan(double balance);

  /// Stops and releases the player. Idempotent.
  Future<void> release();
}

/// A lightweight second just_audio player for previewing the next or previous
/// track while the user drags the track swipe. It has no audio_service
/// handler, never takes audio focus and is created per swipe and released
/// after it.
class PreviewPlayer implements PreviewVoice {
  PreviewPlayer(this.downloads, {AudioPlayer? player})
    : _player =
          player ??
          AudioPlayer(
            handleInterruptions: false,
            androidApplyAudioAttributes: false,
            handleAudioSessionActivation: false,
          ) {
    _pan = PanChannel(idProvider: () => _player.playerId);
  }

  final DownloadService downloads;
  final AudioPlayer _player;
  late final PanChannel _pan;
  bool _released = false;

  @override
  Duration get position => _player.position;

  @override
  Future<void> start(Track track) async {
    final path = track.localPath;
    final onDisk = path != null && path.isNotEmpty && File(path).existsSync();
    final AudioSource source;
    if (onDisk) {
      source = AudioSource.file(path);
    } else {
      // Same as the main player: start TDLib at the beginning, then stream.
      final file = await downloads.startStreaming(track, offset: 0);
      final done =
          file.local.isDownloadingCompleted &&
          file.local.path.isNotEmpty &&
          File(file.local.path).existsSync();
      source = done
          ? AudioSource.file(file.local.path)
          : TelegramAudioSource(track, downloads);
    }
    if (_released) return;
    await _player.setVolume(0);
    await _player.setAudioSource(source);
    if (_released) return;
    unawaited(
      _player.play().catchError((Object e) {
        Diagnostics.log('preview', 'play() failed: $e');
      }),
    );
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_released) return;
    await _player.setVolume(volume.clamp(0.0, 1.0).toDouble());
  }

  @override
  void setPan(double balance) {
    if (_released) return;
    // The "Stereo swipe effect" setting governs the preview's pan too.
    if (!StereoPan.enabled && balance != 0) return;
    _pan.enabled = true;
    _pan.setBalance(balance);
  }

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    _pan.dispose();
    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (e) {
      Diagnostics.log('preview', 'dispose failed: $e');
    }
  }
}
