import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../backup/backup_service.dart';
import 'providers.dart';
import 'storage_providers.dart';

// Package I owns the bodies; P0a provides the final names.

final backupFilesProvider =
    Provider<BackupFiles>((ref) => ChannelBackupFiles());

final backupServiceProvider = Provider<BackupService>((ref) => BackupService(
      ref.watch(repositoryProvider),
      ref.watch(sharedPreferencesProvider),
    ));
