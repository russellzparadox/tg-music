import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widget/widget_bridge.dart';
import 'providers.dart';

/// Constructed and started on first read (see backgroundServicesProvider).
final widgetBridgeProvider = Provider<WidgetBridge>((ref) {
  final bridge = WidgetBridge(ref.watch(playerServiceProvider));
  unawaited(bridge.start());
  ref.onDispose(() => unawaited(bridge.dispose()));
  return bridge;
});
