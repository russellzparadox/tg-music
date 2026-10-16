import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import 'meta_service.dart';
import 'meta_sources.dart';

final metadataClientProvider = Provider<MetadataClient>((ref) => MetadataClient());

final metaServiceProvider = Provider<MetaService>((ref) => MetaService(
      repo: ref.watch(repositoryProvider),
      client: ref.watch(metadataClientProvider),
    ));
