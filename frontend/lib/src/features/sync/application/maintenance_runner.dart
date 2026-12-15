import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' hide SyncJob;
import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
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
  );
});

/// Which maintenance step is running, for the activity layer (N1/N1+/N3).
enum MaintenanceJobKind { check, cleanup, prune }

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

/// Runs the retention policy's "Auto-check weekly" and "Clean up old
/// versions" switches, mirroring go/internal/maintenance.
class MaintenanceRunner {
  final AppDatabase _database;
  final SyncPolicyService _syncPolicyService;
  final RepositoryConfigService _repositoryConfigService;
  final SelectedRepositorySessionFacade _sessions;
  final ActivityLedgerService _activityLedger;
  final DeviceConditions _conditions;

  /// The step currently running, or null when idle.
  final ValueNotifier<MaintenanceJob?> currentJob =
      ValueNotifier<MaintenanceJob?>(null);

  FFIRepository? _currentFfi;
  MaintenanceJobKind? _currentKind;

  MaintenanceRunner({
    required AppDatabase database,
    required SyncPolicyService syncPolicyService,
    required RepositoryConfigService repositoryConfigService,
    required SelectedRepositorySessionFacade sessions,
    required ActivityLedgerService activityLedger,
    required DeviceConditions conditions,
  }) : _database = database,
       _syncPolicyService = syncPolicyService,
       _repositoryConfigService = repositoryConfigService,
       _sessions = sessions,
       _activityLedger = activityLedger,
       _conditions = conditions;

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
    });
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

  Future<void> evaluateMaintenance() async {
    try {
      final repos = await _syncPolicyService.getRepositoriesWithAutomaticSync();
      repos.sort((a, b) => a.$1.compareTo(b.$1));

      for (final entry in repos) {
        final repositoryId = entry.$1;
        final policy = entry.$2;
        if (policy.mode != SyncMode.backup) continue;
        if (!policy.retention.autoCheck && !policy.retention.autoCleanup) {
          continue;
        }
        // Cheapest check first: this runs on every queue tick.
        if (!await _isDue(repositoryId, policy.retention)) continue;
        final config = await _getRepository(repositoryId);
        // A removed location keeps no maintenance.
        if (config == null) continue;
        // A backup holds the repository lock; maintenance must wait for it.
        if (await _isJobActiveForRepository(repositoryId)) continue;
        final blocked = await _conditions.blockedReason(
          batteryAware: policy.batteryAware,
          chargingOnly: policy.chargingOnly,
          network: policy.network,
        );
        if (blocked != null) continue;

        final cancelled = await _run(config, policy.retention);
        // A cancelled step writes nothing, so the repository runs again on
        // the next evaluation instead of recording a failure.
        if (cancelled) continue;
      }
    } catch (e, st) {
      debugPrint('[MaintenanceRunner] evaluateMaintenance error: $e\n$st');
    }
  }

  /// Runs one repository's due steps in order — check when autoCheck, then
  /// forget and prune when autoCleanup — and writes the last-check
  /// preference plus one activity entry. Prune only runs after a successful
  /// forget, and a failed check does not stop the cleanup steps. Returns true
  /// when a step was cancelled: nothing was written for this repository.
  Future<bool> _run(RepositoryConfig config, RetentionPolicy retention) async {
    var checkRan = false;
    var healthy = false;
    var problems = '';
    var removed = 0;
    var cleanupRan = false;
    FfiException? stepError;

    /// A cancelled step stops the run; any other failure is recorded and
    /// lets the remaining steps run.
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
      if (retention.autoCheck) {
        checkRan = true;
        _beginStep(config, MaintenanceJobKind.check);
        final data = await step(
          () => _call(config, (repo, password) => repo.check(password)),
        );
        if (data != null) {
          final payload = _payload(data);
          healthy = payload['healthy'] == true;
          problems = _summarizeProblems(payload);
        }
      }
      if (retention.autoCleanup) {
        cleanupRan = true;
        _beginStep(config, MaintenanceJobKind.cleanup);
        final data = await step(
          () => _call(
            config,
            (repo, password) => repo.forgetByPolicy(
              password: password,
              policy: retention.toJson(),
            ),
          ),
        );
        final forgetSucceeded = data != null;
        if (data != null) {
          final payload = _payload(data);
          removed =
              (payload['removed_snapshots'] as num?)?.toInt() ??
              (payload['removed'] as List?)?.length ??
              0;
        }
        if (forgetSucceeded) {
          // There is no UI field for the prune threshold yet; 5% is the
          // engine default.
          _beginStep(config, MaintenanceJobKind.prune);
          await step(
            () => _call(config, (repo, password) => repo.prune(password, '5')),
          );
        }
      }
    } on FfiException {
      return true;
    } finally {
      _endRun();
    }

    // Written on success and on failure alike: a broken repository is
    // retried at the next interval, not every evaluation.
    await _writePreference(
      'maintenance_last_check::${config.id}',
      DateTime.now().millisecondsSinceEpoch.toString(),
    );

    var status = 'success';
    var title = 'Maintenance completed';
    var detail = _successDetail(
      checkRan: checkRan,
      cleanupRan: cleanupRan,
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
    return false;
  }

  Future<T> _call<T>(
    RepositoryConfig config,
    Future<T> Function(FFIRepository repo, String password) action,
  ) async {
    // Forget and prune delete data: they must never run on whichever
    // repository another screen connected last, so every step uses this
    // repository's own handle.
    final session = await _sessions.connectRepository(config);
    _currentFfi = session.ffiRepository;
    return action(session.ffiRepository, config.password);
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

  Future<bool> _isJobActiveForRepository(String repositoryId) async {
    final rows =
        await (_database.select(_database.syncJobs)..where(
              (t) =>
                  t.repositoryId.equals(repositoryId) &
                  t.status.equals('active'),
            ))
            .get();
    return rows.isNotEmpty;
  }

  /// Due when the last check is missing, unparseable or older than the
  /// policy's interval; an interval below one hour counts as one hour.
  Future<bool> _isDue(String repositoryId, RetentionPolicy retention) async {
    final hours = retention.checkIntervalHours < 1
        ? 1
        : retention.checkIntervalHours;
    final raw = await _readPreference('maintenance_last_check::$repositoryId');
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
