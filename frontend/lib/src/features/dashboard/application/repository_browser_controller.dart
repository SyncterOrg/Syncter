import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../data/repository_config_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';

final repositoriesProvider = FutureProvider<List<RepositoryConfig>>((
  ref,
) async {
  return ref.watch(repositoryConfigServiceProvider).getRepositories();
});

final storedSelectedRepositoryIdProvider = FutureProvider<String?>((ref) async {
  return ref.watch(repositoryConfigServiceProvider).getSelectedRepositoryId();
});

final selectedRepositoryIdProvider =
    NotifierProvider<SelectedRepositoryIdNotifier, String?>(
      SelectedRepositoryIdNotifier.new,
    );

class SelectedRepositoryIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? value) {
    state = value;
  }
}

final selectedRepositoryProvider = Provider<AsyncValue<RepositoryConfig?>>((
  ref,
) {
  final repositoriesAsync = ref.watch(repositoriesProvider);
  final selectedId = ref.watch(selectedRepositoryIdProvider);

  return repositoriesAsync.whenData((repositories) {
    if (repositories.isEmpty) return null;
    if (selectedId == null || selectedId.trim().isEmpty) {
      return repositories.first;
    }

    for (final repository in repositories) {
      if (repository.id == selectedId) {
        return repository;
      }
    }
    return repositories.first;
  });
});

final repositorySnapshotsProvider =
    FutureProvider.family<List<SnapshotSummary>, RepositoryConfig>((
      ref,
      repository,
    ) async {
      final ffi = ref.read(ffiRepositoryProvider);
      await ffi.connectWithStoredConfig(
        _effectiveRemote(repository),
        repository.path,
        serializedRemoteConfig: repository.rcloneConfig,
      );

      final snapshotIds = await ffi.listSnapshots();
      final summaries = <SnapshotSummary>[];
      for (final id in snapshotIds) {
        try {
          final result = await ffi.getSnapshot(id, repository.password);
          if (result['success'] != true) continue;
          final data = Map<String, dynamic>.from(result['data'] as Map);
          summaries.add(SnapshotSummary.fromJson(data));
        } on Exception {
          // Skip malformed snapshot payloads so one bad snapshot does not block the page.
        }
      }

      summaries.sort((a, b) => b.time.compareTo(a.time));
      return summaries;
    });

final repositoryStatsProvider =
    FutureProvider.family<DashboardStats, RepositoryConfig>((
      ref,
      repository,
    ) async {
      final snapshots = await ref.watch(
        repositorySnapshotsProvider(repository).future,
      );

      var daysSinceLastBackup = -1;
      if (snapshots.isNotEmpty) {
        daysSinceLastBackup = DateTime.now()
            .difference(snapshots.first.time)
            .inDays;
      }

      return DashboardStats(
        totalSnapshots: snapshots.length,
        totalSizeGB: 0,
        daysSinceLastBackup: daysSinceLastBackup,
      );
    });

String effectiveRemoteForRepository(RepositoryConfig repository) {
  return _effectiveRemote(repository);
}

String _effectiveRemote(RepositoryConfig repository) {
  if (repository.remoteName.isNotEmpty) {
    return repository.remoteName;
  }
  return repository.type == 'local' ? '' : repository.type;
}
