import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/track.dart';
import '../telegram/caption_service.dart';
import 'providers.dart';

final captionServiceProvider = Provider<CaptionService>((ref) => CaptionService(
      client: ref.watch(tdClientProvider),
      repo: ref.watch(repositoryProvider),
    ));

/// The text posted with a song's message: the stored caption, or fetched from
/// Telegram once. '' means the message has no text; null means it could not
/// be read.
final trackCaptionProvider =
    FutureProvider.autoDispose.family<String?, Track>((ref, track) {
  return ref.watch(captionServiceProvider).captionFor(track);
});
