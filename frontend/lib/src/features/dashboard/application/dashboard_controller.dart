import 'package:flutter/foundation.dart'; // For debugPrint
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../domain/snapshot_summary.dart';

part 'dashboard_controller.g.dart';

@riverpod
class DashboardController extends _$DashboardController {
  @override
  FutureOr<List<SnapshotSummary>> build() async {
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .maybeConnectSelectedRepository();
      if (session == null) {
        return [];
      }
      return await _fetchSnapshots(
        session.ffiRepository,
        session.repository.id,
      );
    } catch (e) {
      debugPrint('Auto-connect failed: $e');
      // Return empty or rethrow?
      // If offline, maybe we still want to show cached data?
      // For now, failure to connect means no live data.
      return [];
    }
  }

  Future<List<SnapshotSummary>> _fetchSnapshots(
    FFIRepository repo,
    String backupId,
  ) async {
    try {
      final snapshotIds = await repo.listSnapshots();
      final summaries = <SnapshotSummary>[];

      for (final id in snapshotIds) {
        try {
          final result = await repo.getSnapshot(id, backupId);
          if (result['success'] == true) {
            final jsonMap = Map<String, dynamic>.from(result['data'] as Map);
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
    daysSinceLastBackup: daysSinceLastBackup,
    lastBackupTime: snapshots.isEmpty ? null : snapshots.first.time,
  );
}
