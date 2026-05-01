import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/ffi/repository.dart';
import '../data/repository_metadata_cache_service.dart';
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
    if (repositories.isEmpty) {
      return null;
    }

    if (selectedId != null && selectedId.trim().isNotEmpty) {
      for (final repository in repositories) {
        if (repository.id == selectedId &&
            RepositoryCapabilities.canUseRepository(repository)) {
          return repository;
        }
      }
    }

    return RepositoryCapabilities.firstUsableRepository(repositories);
  });
});

final repositorySnapshotsProvider = FutureProvider.family<List<SnapshotSummary>, RepositoryConfig>((
  ref,
  repository,
) async {
  final ffi = ref.read(ffiRepositoryProvider);
  final store = ref.read(repositoryMetadataStoreProvider);
  final stopwatch = Stopwatch()..start();
  final remote = _effectiveRemote(repository);
  debugPrint(
    '[RepositorySnapshots] start repo=${repository.name} remote=$remote path=${repository.path}',
  );

  final storedData = await store.getRepositorySnapshotData(repository.id);

  try {
    await ffi.connectWithStoredConfig(
      remote,
      repository.path,
      serializedRemoteConfig: repository.rcloneConfig,
    );

    final snapshotIds = await ffi.listSnapshots();
    final snapshotFingerprint = store.snapshotIdsFingerprint(snapshotIds);

    if (storedData != null &&
        storedData.snapshotIdsFingerprint == snapshotFingerprint &&
        storedData.summaries.length == snapshotIds.length) {
      await store.markRepositorySnapshotDataCurrent(repository.id);
      debugPrint(
        '[RepositorySnapshots] stored-data-current repo=${repository.name} ids=${snapshotIds.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return storedData.summaries;
    }

    await ffi.prepareRepository(repository.password);

    final rawSummaries = await ffi.getSnapshotSummariesBatch(
      snapshotIds,
      repository.password,
    );
    final summaries = <SnapshotSummary>[];
    for (final entry in rawSummaries) {
      try {
        summaries.add(SnapshotSummary.fromJson(entry));
      } on Exception {
        // Skip malformed snapshot payloads so one bad snapshot does not block the page.
      }
    }

    summaries.sort((a, b) => b.time.compareTo(a.time));
    await store.upsertRepositorySnapshotData(
      repository.id,
      snapshotIds,
      summaries,
    );
    await store.pruneSnapshotDirectoryEntries(repository.id, snapshotIds);
    debugPrint(
      '[RepositorySnapshots] done repo=${repository.name} ids=${snapshotIds.length} summaries=${summaries.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return summaries;
  } on Exception catch (error) {
    if (storedData != null) {
      debugPrint(
        '[RepositorySnapshots] using stored-data repo=${repository.name} summaries=${storedData.summaries.length} elapsed=${stopwatch.elapsedMilliseconds}ms error=$error',
      );
      return storedData.summaries;
    }
    rethrow;
  }
});

final repositoryStatsProvider =
    FutureProvider.family<DashboardStats, RepositoryConfig>((
      ref,
      repository,
    ) async {
      final store = ref.read(repositoryMetadataStoreProvider);
      final snapshots = await ref.watch(
        repositorySnapshotsProvider(repository).future,
      );

      var daysSinceLastBackup = -1;
      if (snapshots.isNotEmpty) {
        daysSinceLastBackup = DateTime.now()
            .difference(snapshots.first.time)
            .inDays;
      }

      // Try the cached stats first — if already computed, return immediately.
      final cachedStats = await store.getRepositoryStats(repository.id);
      if (cachedStats != null && cachedStats.statsLoaded) {
        return cachedStats.copyWith(
          totalSnapshots: snapshots.length,
          daysSinceLastBackup: daysSinceLastBackup,
        );
      }

      // Cache miss — fetch from FFI (slow, traverses entire repository).
      try {
        final ffi = ref.read(ffiRepositoryProvider);
        await ffi.connectWithStoredConfig(
          _effectiveRemote(repository),
          repository.path,
          serializedRemoteConfig: repository.rcloneConfig,
        );
        final raw = await ffi.getRepoStats(repository.password);
        if (raw['error'] == null) {
          await store.upsertRepositoryStats(repository.id, raw);
          final totalSizeBytes =
              (raw['total_size_bytes'] as num?)?.toInt() ?? 0;
          final totalFileCount =
              (raw['total_file_count'] as num?)?.toInt() ?? 0;
          final compressionSpaceSaving =
              (raw['compression_space_saving'] as num?)?.toDouble() ?? 0.0;
          final compressionRatio =
              (raw['compression_ratio'] as num?)?.toDouble() ?? 0.0;
          debugPrint(
            '[RepositoryStats] fetched totalSizeBytes=$totalSizeBytes '
            'totalFileCount=$totalFileCount repo=${repository.name}',
          );
          return DashboardStats(
            totalSnapshots: snapshots.length,
            totalSizeBytes: totalSizeBytes,
            daysSinceLastBackup: daysSinceLastBackup,
            totalFileCount: totalFileCount,
            compressionSpaceSaving: compressionSpaceSaving,
            compressionRatio: compressionRatio,
            statsLoaded: true,
          );
        }
      } on Exception catch (e) {
        debugPrint('[RepositoryStats] FFI error: $e');
      }

      // FFI failed — return minimal stats without storage info.
      return DashboardStats(
        totalSnapshots: snapshots.length,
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
