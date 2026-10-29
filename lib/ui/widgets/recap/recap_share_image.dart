import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../data/recap_dao.dart';
import 'recap_helpers.dart';
import 'recap_share_card.dart';

/// Draws [recap]'s share card off-screen and returns it as a PNG of 1080 x
/// 1920 px, or null when nothing could be drawn.
///
/// The card goes into the root [Overlay] at a far-left position, so it is
/// laid out and painted but never seen. Covers are decoded first, and two
/// frames are awaited, so the image has the artwork and not placeholders.
Future<Uint8List?> renderRecapImage(BuildContext context, Recap recap) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;

  final dpr = MediaQuery.devicePixelRatioOf(context);
  final coverWidth = (recapShareCoverSize * dpr).round();
  final decoding = [
    for (final path in recapCollagePaths(recap).whereType<String>())
      precacheImage(
        ResizeImage(FileImage(File(path)), width: coverWidth),
        context,
        onError: (_, _) {},
      ),
  ];
  await Future.wait(decoding);

  final key = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -(recapShareSize.width + 4000),
      top: 0,
      child: RepaintBoundary(
        key: key,
        child: RecapShareCard(recap: recap),
      ),
    ),
  );

  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    final boundary = key.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;

    final image = await boundary.toImage(pixelRatio: recapShareRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    entry.remove();
  }
}
