import '../player/player_service.dart';

/// Keeps the home-screen widget in step with playback (feature H).
/// Skeleton: the Wave 2 owner replaces the bodies.
class WidgetBridge {
  WidgetBridge(this.player);
  final PlayerService player;

  Future<void> start() async {}
  Future<void> dispose() async {}
}
