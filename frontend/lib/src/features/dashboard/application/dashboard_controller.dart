import 'package:flutter/foundation.dart'; // For debugPrint
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../../core/ffi/repository.dart';
import '../domain/snapshot_summary.dart';
import '../data/repository_config_service.dart';

part 'dashboard_controller.g.dart';

@riverpod
class DashboardController extends _$DashboardController {
  @override
  FutureOr<List<SnapshotSummary>> build() async {
    // 1. Load config
    final configService = ref.read(repositoryConfigServiceProvider);
    final repos = await configService.getRepositories();

    if (repos.isEmpty) {
      return [];
    }

    // 2. Connect to the first repo (Multiplexing TODO)
    final repoConfig = repos.first;
    final password = repoConfig.password;
    final ffi = ref.read(ffiRepositoryProvider);
    try {
      // Use stored remoteName; fall back to type-based guess for legacy configs
      final remoteName = repoConfig.remoteName.isNotEmpty
          ? repoConfig.remoteName
          : (repoConfig.type == 'local' ? '' : repoConfig.type);
      await ffi.connectWithStoredConfig(
        remoteName,
        repoConfig.path,
        serializedRemoteConfig: repoConfig.rcloneConfig,
      );
    } catch (e) {
      debugPrint('Auto-connect failed: $e');
      // Return empty or rethrow?
      // If offline, maybe we still want to show cached data?
      // For now, failure to connect means no live data.
      return [];
    }

    // 3. Fetch snapshots
    return _fetchSnapshots(password);
  }

  Future<List<SnapshotSummary>> _fetchSnapshots(String password) async {
    final repo = ref.read(ffiRepositoryProvider);
    try {
      final snapshotIds = await repo.listSnapshots();
      final summaries = <SnapshotSummary>[];

      for (final id in snapshotIds) {
        try {
          final result = await repo.getSnapshot(id, password);
          if (result['success'] == true) {
            final jsonMap =
                Map<String, dynamic>.from(result['data'] as Map);
            summaries.add(SnapshotSummary.fromJson(jsonMap));
          }
        } catch (e) {
          // Skip malformed snapshots
          // ignore: avoid_print
          print('Error parsing snapshot $id: $e');
        }
      }

      // Sort by time descending
      summaries.sort((a, b) => b.time.compareTo(a.time));

      return summaries;
    } catch (e) {
      // If FFI fails (e.g. no backend connected), return empty or rethrow
      // ignore: avoid_print
      print('Fetch snapshots failed: $e');
      return [];
    }
  }
}

@riverpod
Future<DashboardStats> dashboardStats(Ref ref) async {
  final snapshots = await ref.watch(dashboardControllerProvider.future);

  // Compute days since last backup from most recent snapshot
  int daysSinceLastBackup = -1; // -1 means no backups
  if (snapshots.isNotEmpty) {
    final lastBackup = snapshots.first.time; // Already sorted descending
    daysSinceLastBackup = DateTime.now().difference(lastBackup).inDays;
  }

  return DashboardStats(
    totalSnapshots: snapshots.length,
    totalSizeGB: 0, // Actual size requires repo stats from backend
    daysSinceLastBackup: daysSinceLastBackup,
  );
}
