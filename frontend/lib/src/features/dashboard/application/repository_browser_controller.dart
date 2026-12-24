import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/vault/vault_providers.dart';
import '../../settings/application/pending_repository_removal_provider.dart';
import '../../account/application/space_repositories_provider.dart';
import '../data/repository_config_service.dart';
import '../data/repository_metadata_cache_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';
import 'storage_check.dart';

final repositoriesProvider = FutureProvider<List<RepositoryConfig>>((
  ref,
) async {
  // Backup passwords live in the vault and read as empty while it is locked;
  // reload once it unlocks so no screen keeps the empty copies.
  ref.watch(vaultGateControllerProvider);
  final pendingRemoval = ref.watch(pendingRepositoryRemovalProvider);
  final repositories = await ref
      .watch(repositoryConfigServiceProvider)
      .getRepositories();
  if (pendingRemoval.isEmpty) return repositories;
  return [
    for (final repository in repositories)
      if (!pendingRemoval.contains(repository.id)) repository,
  ];
});

/// Bounds concurrent slow repository traversals (getRepoStats) so a
/// dashboard grid with many visible repositories does not launch N restic
/// processes at once on first paint. Stats are already persisted in the
/// metadata store, so this only serializes first-load cache misses.
final _statsFfiSlots = _FfiSlotLimiter(2);

class _FfiSlotLimiter {
  _FfiSlotLimiter(this.maxConcurrent);

  final int maxConcurrent;
  int _active = 0;
  final List<Completer<void>> _waiters = [];

  Future<void> acquire() async {
    if (_active < maxConcurrent) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    await completer.future;
    _active++;
  }

  void release() {
    _active--;
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
    }
  }
}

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
  final repositoriesAsync = ref.watch(spaceRepositoriesProvider);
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

/// Whether a failed look at the storage says something about the storage: not
/// when it was stopped, or when a clean-up holds the backup for a moment.
bool _isStorageProblem(Object error) =>
    !isCancelledError(error) &&
    !(error is FfiException && error.isRepositoryLocked);

/// Locations whose version list was checked against the remote in this run.
final _versionsCheckedThisRun = <String>{};

final repositorySnapshotsProvider = FutureProvider.family<List<SnapshotSummary>, RepositoryConfig>((
  ref,
  repository,
) async {
  final facade = ref.read(selectedRepositorySessionFacadeProvider);
  final store = ref.read(repositoryMetadataStoreProvider);
  final check = ref.read(storageCheckProvider(repository.id).notifier);
  final storedData = await store.getRepositorySnapshotData(repository.id);

  // First load in this run (app start): show the stored list at once and
  // check the remote in the background. The check needs a connection
  // first (an SSH handshake, cloud API lookups), which left the dashboard
  // waiting for every location. Later loads (after a backup, forget or
  // refresh) check before returning, as before.
  if (storedData != null && _versionsCheckedThisRun.add(repository.id)) {
    unawaited(() async {
      try {
        final session = await facade.connectRepository(repository);
        final ids = await session.ffiRepository.listSnapshots();
        check.passed();
        final current =
            storedData.snapshotIdsFingerprint ==
                store.snapshotIdsFingerprint(ids) &&
            storedData.summaries.length == ids.length;
        if (!current && ref.mounted) ref.invalidateSelf();
      } catch (error) {
        if (_isStorageProblem(error)) check.failed(error);
        debugPrint(
          '[RepositorySnapshots] background check failed repo=${repository.name} error=$error',
        );
      }
    }());
    return storedData.summaries;
  }
  _versionsCheckedThisRun.add(repository.id);

  final stopwatch = Stopwatch()..start();
  try {
    final session = await facade.connectRepository(repository);
    final ffi = session.ffiRepository;
    final remote = session.effectiveRemote;
    debugPrint(
      '[RepositorySnapshots] start repo=${repository.name} remote=$remote path=${repository.path}',
    );

    final snapshotIds = await ffi.listSnapshots();
    check.passed();
    final snapshotFingerprint = store.snapshotIdsFingerprint(snapshotIds);

    if (storedData != null &&
        storedData.snapshotIdsFingerprint == snapshotFingerprint &&
        storedData.summaries.length == snapshotIds.length) {
      check.passed(unreadable: 0);
      await store.markRepositorySnapshotDataCurrent(repository.id);
      debugPrint(
        '[RepositorySnapshots] stored-data-current repo=${repository.name} ids=${snapshotIds.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return storedData.summaries;
    }

    await ffi.prepareRepository(repository.id);

    final rawSummaries = await ffi.getSnapshotSummariesBatch(
      snapshotIds,
      repository.id,
    );
    final summaries = <SnapshotSummary>[];
    for (final entry in rawSummaries) {
      try {
        summaries.add(SnapshotSummary.fromJson(entry));
      } on Exception {
        // Skip malformed snapshot payloads so one bad snapshot does not block the page.
      }
    }

    // The engine leaves out a version it cannot read.
    check.passed(unreadable: snapshotIds.length - summaries.length);
    summaries.sort((a, b) => b.time.compareTo(a.time));
    await store.upsertRepositorySnapshotData(
      repository.id,
      snapshotIds,
      summaries,
    );
    try {
      await store.pruneSnapshotDirectoryEntries(repository.id, snapshotIds);
    } on Exception catch (error) {
      // Only stored folder lists are left over; the version list is good.
      debugPrint('[RepositorySnapshots] folder lists not pruned: $error');
    }
    debugPrint(
      '[RepositorySnapshots] done repo=${repository.name} ids=${snapshotIds.length} summaries=${summaries.length} elapsed=${stopwatch.elapsedMilliseconds}ms',
    );
    return summaries;
  } on Exception catch (error) {
    if (_isStorageProblem(error)) check.failed(error);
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

      final lastBackupTime = snapshots.isEmpty ? null : snapshots.first.time;
      // Try the cached stats first — if already computed, return immediately.
      final cachedStats = await store.getRepositoryStats(repository.id);
      if (cachedStats != null && cachedStats.statsLoaded) {
        return cachedStats.copyWith(
          totalSnapshots: snapshots.length,
          daysSinceLastBackup: daysSinceLastBackup,
          lastBackupTime: lastBackupTime,
        );
      }

      // Cache miss — fetch from FFI (slow, traverses entire repository).
      // Bound concurrency (see _statsFfiSlots) across repository cards.
      await _statsFfiSlots.acquire();
      try {
        final session = await ref
            .read(selectedRepositorySessionFacadeProvider)
            .connectRepository(repository);
        final ffi = session.ffiRepository;
        final raw = await ffi.getRepoStats(repository.id);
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
            lastBackupTime: lastBackupTime,
            totalFileCount: totalFileCount,
            compressionSpaceSaving: compressionSpaceSaving,
            compressionRatio: compressionRatio,
            statsLoaded: true,
          );
        }
      } on Exception catch (e) {
        debugPrint('[RepositoryStats] FFI error: $e');
      } finally {
        _statsFfiSlots.release();
      }

      // FFI failed — return minimal stats without storage info.
      return DashboardStats(
        totalSnapshots: snapshots.length,
        daysSinceLastBackup: daysSinceLastBackup,
        lastBackupTime: lastBackupTime,
      );
    });

String effectiveRemoteForRepository(RepositoryConfig repository) {
  return SelectedRepositorySessionFacade.effectiveRemoteForRepository(
    repository,
  );
}
