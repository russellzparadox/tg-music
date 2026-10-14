import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/export_dao.dart';
import '../export/media_export_service.dart';
import 'providers.dart';

final exportDaoProvider = Provider<ExportDao>(
  (ref) => ExportDao(ref.watch(repositoryProvider)),
);

final mediaExportServiceProvider = Provider<MediaExportService>(
  (ref) => MediaExportService(
    ref.watch(downloadServiceProvider),
    ref.watch(exportDaoProvider),
  ),
);
