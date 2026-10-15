import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';

import '../core/diagnostics.dart';
import '../core/models/track.dart';

/// The second voice of an AutoMix transition, as the player service sees it.
/// Faked in tests.
abstract class MixVoice {
  /// Loads the local file of [track], positioned at [at], paused and silent,
  /// at [speed]. Completes when ready to [play].
  Future<void> prepare(Track track, Duration at, double speed);

  Future<void> play();

  /// Pauses without releasing (the user paused mid-mix); [play] resumes.
  Future<void> pause();

  /// True once the voice can no longer produce sound (load or decoder
  /// error). The mix then gives the outgoing song back its volume.
  bool get failed;

  Duration get position;

  /// The just_audio id of the voice's player (key of its native effects), or
  /// null when it has none.
  String? get playerId;

  Future<void> setVolume(double volume);

  Future<void> setSpeed(double speed);

  /// Stops and releases the player. Idempotent.
  Future<void> release();
}

/// A lightweight just_audio player for the incoming song of a mix: no
/// audio_service handler and no audio focus.
class MixDeck implements MixVoice {
  MixDeck({AudioPlayer? player})
    : _player =
          player ??
          AudioPlayer(
            handleInterruptions: false,
            androidApplyAudioAttributes: false,
            handleAudioSessionActivation: false,
          );

  final AudioPlayer _player;
  bool _released = false;
  bool _failed = false;
  StreamSubscription<PlayerException>? _errors;

  @override
  bool get failed => _failed;

  @override
  Duration get position => _player.position;

  @override
  String? get playerId {
    try {
      return _player.playerId;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> prepare(Track track, Duration at, double speed) async {
    final path = track.localPath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      throw StateError('mix deck needs a local file');
    }
    _errors = _player.errorStream.listen(
      (e) {
        _failed = true;
        Diagnostics.log('mix', 'deck error: ${e.code} ${e.message}');
      },
      onError: (Object e) {
        _failed = true;
        Diagnostics.log('mix', 'deck error: $e');
      },
    );
    await _player.setVolume(0);
    await _player.setSpeed(speed);
    await _player.setAudioSource(AudioSource.file(path), initialPosition: at);
    if (_released) throw StateError('released');
  }

  @override
  Future<void> play() async {
    if (_released) return;
    unawaited(
      _player.play().catchError((Object e) {
        Diagnostics.log('mix', 'deck play() failed: $e');
      }),
    );
  }

  @override
  Future<void> pause() async {
    if (_released) return;
    try {
      await _player.pause();
    } catch (e) {
      Diagnostics.log('mix', 'deck pause failed: $e');
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_released) return;
    await _player.setVolume(volume.clamp(0.0, 1.0).toDouble());
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (_released) return;
    await _player.setSpeed(speed.clamp(0.5, 2.0).toDouble());
  }

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    unawaited(_errors?.cancel());
    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _player.dispose();
    } catch (e) {
      Diagnostics.log('mix', 'deck dispose failed: $e');
    }
  }
}
