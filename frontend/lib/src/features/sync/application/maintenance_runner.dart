import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/app_runtime.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../backup/application/backup_queue_controller.dart';
import '../../dashboard/data/activity_ledger_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/device_conditions.dart';
import '../data/sync_policy_service.dart';
import '../domain/sync_types.dart';

final maintenanceRunnerProvider = Provider<MaintenanceRunner>((ref) {
  return MaintenanceRunner(
    database: ref.watch(appDatabaseProvider),
    syncPolicyService: ref.watch(syncPolicyServiceProvider),
    repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
    sessions: ref.watch(selectedRepositorySessionFacadeProvider),
    activityLedger: ref.watch(activityLedgerServiceProvider),
    conditions: ref.watch(deviceConditionsProvider),
    // A running manual backup holds the storage lock. Queued and paused ones
    // do not.
    backupBusy: (repositoryId) => ref
        .read(backupQueueControllerProvider)
        .jobs
        .any((job) => job.repository.id == repositoryId && job.isActive),
    // A manual backup of any storage holds the shared slot while it runs
    // Queued or paused ones do not.
    backupSlotBusy: () =>
        ref.read(backupQueueControllerProvider).jobs.any((job) => job.isActive),
    // A phone cleanup takes the same slot a backup takes, for its whole run, so
    // a backup never starts beside it. Desktop cleanups run in
    // the Go scheduler, not here.
    acquireSlot: kIsWeb
        ? null
        : (owner) => ref
              .read(schedulerTransportProvider)
              .acquireBackupSlot(jobId: owner)
              .acquired,
    releaseSlot: kIsWeb
        ? null
        : (owner) =>
              ref.read(schedulerTransportProvider).releaseBackupSlot(owner),
  );
});

/// Which maintenance step is running, for the activity layer (the pill, list and Activity screen).
enum MaintenanceJobKind { check, cleanup, prune, unlock }

/// app_preferences key of a storage's last health check. The Go daemon
/// (go/internal/maintenance) reads and writes the same key.
String checkLastRunKey(String repositoryId) =>
    'maintenance_last_check::$repositoryId';

/// app_preferences key of a storage's last cleanup (forget and prune). Cancel
/// on a waiting cleanup writes it; the Go daemon reads the same key.
String cleanupLastRunKey(String repositoryId) =>
    'maintenance_last_cleanup::$repositoryId';

/// The maintenance step currently running, as the activity layer draws it.
@immutable
class MaintenanceJob {
  const MaintenanceJob({
    required this.repository,
    required this.kind,
    required this.startedAt,
    required this.cancellable,
  });

  final RepositoryConfig repository;
  final MaintenanceJobKind kind;
  final DateTime startedAt;
  final bool cancellable;
}

/// A cleanup waiting behind a backup of its storage. [name] is the backup's own
/// name, so the row reads "Cleanup · `name`".
@immutable
class WaitingCleanup {
  const WaitingCleanup({required this.id, required this.name});

  factory WaitingCleanup.fromRepository(RepositoryConfig config) =>
      WaitingCleanup(id: config.id, name: config.name);

  final String id;
  final String name;
}

/// Runs the retention policy's "Auto-check weekly" and "Clean up old
/// versions" switches, mirroring go/internal/maintenance.
class MaintenanceRunner {
  final AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final RepositoryConfigService _repositoryConfigService;
  final SelectedRepositorySessionFacade _sessions;
  final ActivityLedgerService _activityLedger;
  final DeviceConditions _conditions;
  final bool Function(String repositoryId) _backupBusy;
  final bool Function() _backupSlotBusy;
  final bool Function(String owner)? _acquireSlot;
  final void Function(String owner)? _releaseSlot;
  final AppRuntimeProfile _runtime;

  /// The step currently running, or null when idle.
  final ValueNotifier<MaintenanceJob?> currentJob =
      ValueNotifier<MaintenanceJob?>(null);

  /// Locations whose due cleanup waits for a backup or sync of the same
  /// storage. The Backup queue and Activity show them until they run.
  final ValueNotifier<List<RepositoryConfig>> waitingCleanups =
      ValueNotifier<List<RepositoryConfig>>(const []);

  FFIRepository? _currentFfi;
  MaintenanceJobKind? _currentKind;

  /// True while [evaluateMaintenance] runs; a second call returns at once.
  bool _evaluating = false;

  /// Storages cancelled during the current pass. The pass must not queue
  /// them again, even if it read them as due before the Cancel.
  final Set<String> _cancelledThisPass = <String>{};

  MaintenanceRunner({
    required AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required RepositoryConfigService repositoryConfigService,
    required SelectedRepositorySessionFacade sessions,
    required ActivityLedgerService activityLedger,
    required DeviceConditions conditions,
    bool Function(String repositoryId)? backupBusy,
    bool Function()? backupSlotBusy,
    bool Function(String owner)? acquireSlot,
    void Function(String owner)? releaseSlot,
    AppRuntimeProfile? runtime,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _repositoryConfigService = repositoryConfigService,
       _sessions = sessions,
       _activityLedger = activityLedger,
       _conditions = conditions,
       _backupBusy = backupBusy ?? ((_) => false),
       _backupSlotBusy = backupSlotBusy ?? (() => false),
       _acquireSlot = acquireSlot,
       _releaseSlot = releaseSlot,
       _runtime = runtime ?? AppRuntime.profile;

  /// The × on a cleanup row: drops only the cleanup of [config]. A cleanup
  /// step that is running stops; a running health check
  /// finishes and the pass skips the cleanup. Only the cleanup's
  /// own last-run time moves to now, so it comes due again one interval later
  /// and the health check keeps its time.
  Future<void> cancelWaitingCleanup(RepositoryConfig config) async {
    _cancelledThisPass.add(config.id);
    final running = currentJob.value;
    if (running != null &&
        running.repository.id == config.id &&
        (running.kind == MaintenanceJobKind.cleanup ||
            running.kind == MaintenanceJobKind.prune)) {
      await cancelCurrent();
    }
    await _writePreference(
      cleanupLastRunKey(config.id),
      DateTime.now().millisecondsSinceEpoch.toString(),
    );
    _setWaitingCleanups([
      for (final waiting in waitingCleanups.value)
        if (waiting.id != config.id) waiting,
    ]);
  }

  void _setWaitingCleanups(List<RepositoryConfig> waiting) {
    final changed =
        waiting.map((repo) => repo.id).join(',') !=
        waitingCleanups.value.map((repo) => repo.id).join(',');
    if (changed) waitingCleanups.value = List.unmodifiable(waiting);
  }

  /// Stops the step [currentJob] names, if any. The step then fails with a
  /// cancelled [FfiException] and nothing is written for this repository.
  Future<void> cancelCurrent() async {
    final ffi = _currentFfi;
    final kind = _currentKind;
    if (ffi == null || kind == null) return;
    await ffi.cancelOperation(switch (kind) {
      MaintenanceJobKind.check => EngineOperation.check,
      MaintenanceJobKind.cleanup => EngineOperation.forget,
      MaintenanceJobKind.prune => EngineOperation.prune,
      MaintenanceJobKind.unlock => EngineOperation.unlock,
    });
  }

  /// Removes repository locks as a tracked, cancellable job. [cancelCurrent]
  /// stops it cleanly between lock removals; locks already removed stay gone.
  Future<int> unlockRepository(
    RepositoryConfig config, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    _beginStep(config, MaintenanceJobKind.unlock);
    try {
      final session = await _sessions.connectRepository(config);
      _currentFfi = session.ffiRepository;
      return await session.ffiRepository.unlockRepository(
        config.id,
        removeAll: removeAll,
        confirm: confirm,
      );
    } finally {
      _endRun();
    }
  }

  void _beginStep(RepositoryConfig config, MaintenanceJobKind kind) {
    _currentKind = kind;
    currentJob.value = MaintenanceJob(
      repository: config,
      kind: kind,
      startedAt: DateTime.now(),
      cancellable: true,
    );
  }

  void _endRun() {
    _currentFfi = null;
    _currentKind = null;
    currentJob.value = null;
  }

  /// Runs the due steps. With [listOnly] nothing runs: the pass only refreshes
  /// [waitingCleanups], so the Backup queue shows a cleanup while a backup of
  /// another storage runs.
  Future<void> evaluateMaintenance({bool listOnly = false}) async {
    if (_evaluating) return;
    _evaluating = true;
    _cancelledThisPass.clear();
    final waiting = <RepositoryConfig>[];
    try {
      final repos = await _syncPolicyService.getRepositoriesWithAutomaticSync();
      repos.sort((a, b) => a.$1.compareTo(b.$1));
      final slotBusy = _backupSlotBusy() || await _isBackupSyncActive();

      for (final entry in repos) {
        final repositoryId = entry.$1;
        final policy = entry.$2;
        if (policy.mode != SyncMode.backup) continue;
        final retention = policy.retention;
        if (!retention.autoCheck && !retention.autoCleanup) continue;
        // Cheapest check first: this runs on every queue tick. Each step has
        // its own last-run time, so a cancelled cleanup leaves the check alone.
        final checkDue =
            retention.autoCheck &&
            await _isDue(checkLastRunKey(repositoryId), retention);
        final cleanupDue =
            retention.autoCleanup &&
            await _isDue(cleanupLastRunKey(repositoryId), retention);
        if (!checkDue && !cleanupDue) continue;
        final config = await _getRepository(repositoryId);
        // A removed location keeps no maintenance, and a browser cannot open
        // one in a local folder.
        if (config == null ||
            !RepositoryCapabilities.describeForProfile(
              config,
              _runtime,
            ).isAvailable) {
          continue;
        }
        // The backup rules (battery, charging, Wi-Fi) hold a step back. It shows
        // no row and starts when the rules allow.
        final blocked = await _conditions.blockedReason(
          batteryAware: policy.batteryAware,
          chargingOnly: policy.chargingOnly,
          network: policy.network,
        );
        if (blocked != null) continue;
        // A running backup or sync of this storage holds the repository lock,
        // and any running backup holds the shared slot. The step waits, shows
        // in the Backup queue, and runs after them.
        if (slotBusy ||
            await _isJobBusyForRepository(repositoryId) ||
            _backupBusy(repositoryId)) {
          if (cleanupDue && !_cancelledThisPass.contains(repositoryId)) {
            waiting.add(config);
          }
          continue;
        }
        // A Cancel can land while this pass awaited the reads above.
        if (_cancelledThisPass.contains(repositoryId) || listOnly) continue;

        // The steps hold the shared backup slot for the whole run, as a backup
        // does, so no backup starts beside them. A slot that is taken shows
        // the cleanup as waiting.
        final owner = 'maintenance:$repositoryId';
        if (!_tryAcquireSlot(owner)) {
          if (cleanupDue && !_cancelledThisPass.contains(repositoryId)) {
            waiting.add(config);
          }
          continue;
        }
        try {
          // A cancelled step writes nothing, so the repository runs again on
          // the next evaluation instead of recording a failure.
          await _run(
            config,
            retention,
            checkDue: checkDue,
            cleanupDue: cleanupDue,
          );
        } finally {
          _releaseSlotFor(owner);
        }
      }
    } catch (e, st) {
      debugPrint('[MaintenanceRunner] evaluateMaintenance error: $e\n$st');
    } finally {
      // Built from this pass only: a Cancel that landed during the pass must
      // not bring its row back.
      _setWaitingCleanups([
        for (final config in waiting)
          if (!_cancelledThisPass.contains(config.id)) config,
      ]);
      _evaluating = false;
    }
  }

  /// Runs one repository's due steps in order — check when [checkDue], then
  /// forget and prune when [cleanupDue] — and writes each finished step's
  /// last-run preference plus one activity entry. Prune only runs after a
  /// successful forget, and a failed check does not stop the cleanup steps. A
  /// cleanup that a Cancel reached is skipped or stopped, and writes nothing
  /// here (its Cancel wrote its own time); a finished check is still recorded.
  /// Returns true when a step was cancelled.
  Future<bool> _run(
    RepositoryConfig config,
    RetentionPolicy retention, {
    required bool checkDue,
    required bool cleanupDue,
  }) async {
    var checkRan = false;
    var healthy = false;
    var problems = '';
    var removed = 0;
    var cleanupRan = false;
    var cancelled = false;
    FfiException? stepError;

    /// A cancelled step stops the steps of this run; any other failure is
    /// recorded and lets the remaining steps run.
    Future<T?> step<T>(Future<T> Function() body) async {
      try {
        return await body();
      } on FfiException catch (error) {
        if (error.isCancelled) rethrow;
        stepError ??= error;
        return null;
      }
    }

    try {
      if (checkDue) {
        _beginStep(config, MaintenanceJobKind.check);
        final data = await step(
          () => _call(config, (repo, backupId) => repo.check(backupId)),
        );
        checkRan = true;
        if (data != null) {
          final payload = _payload(data);
          healthy = payload['healthy'] == true;
          problems = _summarizeProblems(payload);
        }
      }
      // A Cancel that landed during the check skips the cleanup.
      if (cleanupDue && !_cancelledThisPass.contains(config.id)) {
        cleanupRan = true;
        _beginStep(config, MaintenanceJobKind.cleanup);
        final data = await step(
          () => _call(config, (repo, backupId) {
            _throwIfCancelled(config.id);
            return repo.forgetByPolicy(
              backupId: backupId,
              policy: retention.toJson(),
            );
          }),
        );
        final forgetSucceeded = data != null;
        if (data != null) {
          final payload = _payload(data);
          removed =
              (payload['removed_snapshots'] as num?)?.toInt() ??
              (payload['removed'] as List?)?.length ??
              0;
        }
        if (forgetSucceeded && !_cancelledThisPass.contains(config.id)) {
          // There is no UI field for the prune threshold yet; 5% is the
          // engine default.
          _beginStep(config, MaintenanceJobKind.prune);
          await step(
            () => _call(config, (repo, backupId) {
              _throwIfCancelled(config.id);
              return repo.prune(backupId, '5');
            }),
          );
        }
      }
    } on FfiException {
      // Only a cancelled step reaches here (see [step]).
      cancelled = true;
    } finally {
      _endRun();
    }

    // A cancelled cleanup writes nothing: its Cancel wrote the time, or a
    // generic Cancel leaves it due for the next evaluation.
    final cleanupWritten = cleanupRan && !cancelled;
    if (!checkRan && !cleanupWritten) return cancelled;

    // Written on success and on failure alike: a broken repository is
    // retried at the next interval, not every evaluation.
    final now = DateTime.now().millisecondsSinceEpoch.toString();
    if (checkRan) await _writePreference(checkLastRunKey(config.id), now);
    if (cleanupWritten) {
      await _writePreference(cleanupLastRunKey(config.id), now);
    }

    var status = 'success';
    var title = 'Maintenance completed';
    var detail = _successDetail(
      checkRan: checkRan,
      cleanupRan: cleanupWritten,
      removed: removed,
    );
    final error = stepError;
    if (error != null) {
      status = 'error';
      title = 'Maintenance failed';
      detail = error.message;
    } else if (checkRan && !healthy) {
      status = 'error';
      title = 'Health check found problems';
      detail = problems;
    }
    await _activityLedger.record(
      repositoryId: config.id,
      kind: 'maintenance',
      status: status,
      title: title,
      detail: detail,
    );
    return cancelled;
  }

  /// Stops a cleanup step that a Cancel reached before the step ran its
  /// engine call. The step's own [FfiException] handling then
  /// ends the cleanup alone.
  void _throwIfCancelled(String repositoryId) {
    if (_cancelledThisPass.contains(repositoryId)) {
      throw const FfiException('Cancelled', code: 'CANCELLED');
    }
  }

  Future<T> _call<T>(
    RepositoryConfig config,
    Future<T> Function(FFIRepository repo, String backupId) action,
  ) async {
    // Forget and prune delete data: they must never run on whichever
    // repository another screen connected last, so every step uses this
    // repository's own handle.
    final session = await _sessions.connectRepository(config);
    _currentFfi = session.ffiRepository;
    return action(session.ffiRepository, config.id);
  }

  /// The engine answers with an envelope; some calls already hand back its
  /// payload.
  static Map<String, dynamic> _payload(Map<String, dynamic> result) {
    final data = result['data'];
    if (result.containsKey('healthy') || result.containsKey('removed')) {
      return result;
    }
    return data is Map<String, dynamic> ? data : result;
  }

  /// The one-line detail the ledger shows when a check found something,
  /// capped so one bad repository cannot bloat the ledger.
  static String _summarizeProblems(Map<String, dynamic> data) {
    final errors =
        (data['errors'] as List?)?.map((e) => e.toString()) ?? const <String>[];
    final hints =
        (data['hints'] as List?)?.map((e) => e.toString()) ?? const <String>[];
    final line = [...errors, ...hints].join('; ');
    return line.length > 200 ? '${line.substring(0, 200)}…' : line;
  }

  static String _successDetail({
    required bool checkRan,
    required bool cleanupRan,
    required int removed,
  }) {
    final parts = <String>[
      if (checkRan) 'Health check passed.',
      if (cleanupRan) 'Removed $removed old versions.',
    ];
    return parts.join(' ');
  }

  /// Takes the shared backup slot for [owner]. False when another backup or
  /// cleanup holds it, or the scheduler cannot take it now.
  bool _tryAcquireSlot(String owner) {
    final acquire = _acquireSlot;
    if (acquire == null) return true;
    try {
      return acquire(owner);
    } on SchedulerException catch (error) {
      if (!error.isBackupBusy) {
        debugPrint('[MaintenanceRunner] slot unavailable: ${error.code}');
      }
      return false;
    } on Object catch (error) {
      debugPrint('[MaintenanceRunner] slot unavailable: ${error.runtimeType}');
      return false;
    }
  }

  void _releaseSlotFor(String owner) {
    final release = _releaseSlot;
    if (release == null) return;
    try {
      release(owner);
    } on Object catch (error) {
      debugPrint(
        '[MaintenanceRunner] release slot failed: ${error.runtimeType}',
      );
    }
  }

  /// A scheduled backup holds the shared slot while it runs. Folder syncs take
  /// no slot.
  Future<bool> _isBackupSyncActive() async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) => t.status.equals('active') & t.syncMode.equals('backup'),
            ))
            .get();
    return rows.isNotEmpty;
  }

  /// Only a running job holds the storage. Queued and paused jobs do not
  Future<bool> _isJobBusyForRepository(String repositoryId) async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) =>
                  t.repositoryId.equals(repositoryId) &
                  t.status.equals('active'),
            ))
            .get();
    return rows.isNotEmpty;
  }

  /// Due when the last run under [key] is missing, unparseable or older than
  /// the policy's interval; an interval below one hour counts as one hour.
  Future<bool> _isDue(String key, RetentionPolicy retention) async {
    final hours = retention.checkIntervalHours < 1
        ? 1
        : retention.checkIntervalHours;
    final raw = await _readPreference(key);
    final last = raw == null ? null : int.tryParse(raw.trim());
    if (last == null) return true;
    final since = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(last),
    );
    return since.inHours >= hours;
  }

  Future<RepositoryConfig?> _getRepository(String repositoryId) async {
    try {
      final repos = await _repositoryConfigService.getRepositories();
      return repos.where((r) => r.id == repositoryId).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _writePreference(String key, String value) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: key, value: value),
        );
  }
}
