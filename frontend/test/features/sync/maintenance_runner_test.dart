import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

/// Lets a test decide when automatic maintenance is blocked.
class _AllowConditions implements DeviceConditions {
  String? reason;

  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => reason;
}

class _Configs implements RepositoryConfigService {

  _Configs(this.repositories);
  final List<RepositoryConfig> repositories;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What the maintenance steps did and how check answers.
class _Behaviour {
  final calls = <String>[];
  FfiException? checkError;
  Map<String, dynamic> checkResult = const {'healthy': true};

  /// When set, forget waits on it. A cancel of forget fails it as cancelled.
  Completer<void>? forgetGate;

  /// When set, the health check waits on it after it is recorded.
  Completer<void>? checkGate;
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition never became true');
}

/// Hands out handles bound to the path they connected.
class _Shared implements FFIRepository {
  _Shared(this.behaviour);
  final _Behaviour behaviour;

  @override
  Future<FFIRepository> connectedHandle(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async => _Handle(path, behaviour);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'maintenance used the shared instance: ${invocation.memberName}',
  );
}

class _Handle implements FFIRepository {
  _Handle(this.path, this.behaviour);
  final String path;
  final _Behaviour behaviour;

  @override
  Future<Map<String, dynamic>> check(
    String backupId, {
    bool readData = false,
  }) async {
    behaviour.calls.add('check $path $backupId');
    await behaviour.checkGate?.future;
    final error = behaviour.checkError;
    if (error != null) throw error;
    return behaviour.checkResult;
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String backupId,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    behaviour.calls.add('forget $path $backupId');
    await behaviour.forgetGate?.future;
    return {
      'removed': <String>['a', 'b'],
    };
  }

  @override
  Future<void> prune(
    String backupId,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async => behaviour.calls.add('prune $path $backupId $unusedPercent');

  @override
  Future<int> unlockRepository(
    String backupId, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    behaviour.calls.add('unlock $path $backupId $removeAll $confirm');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return 2;
  }

  @override
  Future<bool> cancelOperation(String kind) async {
    behaviour.calls.add('cancel $kind');
    if (kind == 'forget') {
      behaviour.forgetGate?.completeError(
        const FfiException('cancelled', code: 'CANCELLED'),
      );
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Ledger implements ActivityLedgerService {
  final entries =
      <
        ({
          String repositoryId,
          String kind,
          String status,
          String title,
          String detail,
        })
      >[];

  @override
  Future<void> record({
    required String repositoryId,
    required String kind,
    required String status,
    required String title,
    required String detail,
    bool runComplete = false,
    List<IgnoreProblem> ignoreProblems = const [],
    int? ignoreProblemsCount,
    int skippedCount = 0,
    List<BackupPathIssue> skipped = const [],
    List<String> emptySources = const [],
  }) async {
    entries.add((
      repositoryId: repositoryId,
      kind: kind,
      status: status,
      title: title,
      detail: detail,
    ));
  }

  @override
  Future<List<ActivityLedgerEntry>> recent(String repositoryId) async =>
      const [];

  @override
  Future<List<ActivityLedgerEntry>> allEntries() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase database;
  late SyncPolicyService policies;
  late _Behaviour behaviour;
  late _Ledger ledger;
  late _AllowConditions conditions;
  late MaintenanceRunner runner;

  const repository = RepositoryConfig(
    id: 'a',
    name: 'A',
    path: '/a',
    type: 'local',
  );

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    policies = SyncPolicyService(database: database);
    behaviour = _Behaviour();
    ledger = _Ledger();
    conditions = _AllowConditions();
    final configs = _Configs(const [repository]);
    runner = MaintenanceRunner(
      database: database,
      syncPolicyService: policies,
      repositoryConfigService: configs,
      sessions: SelectedRepositorySessionFacade(_Shared(behaviour), configs),
      activityLedger: ledger,
      conditions: conditions,
    );
  });

  tearDown(() => database.close());

  Future<String?> preference(String key) async {
    final row = await (database.select(
      database.appPreferences,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> savePolicy({
    SyncTrigger trigger = SyncTrigger.scheduled,
    required RetentionPolicy retention,
  }) {
    return policies.savePolicy(
      'a',
      SyncPolicy(mode: SyncMode.backup, trigger: trigger, retention: retention),
    );
  }

  test('the web app never checks or cleans up a local folder', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );
    final configs = _Configs(const [repository]);
    await MaintenanceRunner(
      database: database,
      syncPolicyService: policies,
      repositoryConfigService: configs,
      sessions: SelectedRepositorySessionFacade(_Shared(behaviour), configs),
      activityLedger: ledger,
      conditions: conditions,
      runtime: AppRuntime.profileForVariant(AppVariant.webEmbedded),
    ).evaluateMaintenance();

    expect(behaviour.calls, isEmpty);
    expect(ledger.entries, isEmpty);
  });

  test(
    'a repository checked and cleaned within its interval runs nothing',
    () async {
      await savePolicy(
        retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
      );
      final now = DateTime.now().millisecondsSinceEpoch.toString();
      for (final key in [checkLastRunKey('a'), cleanupLastRunKey('a')]) {
        await database
            .into(database.appPreferences)
            .insertOnConflictUpdate(
              AppPreferencesCompanion.insert(key: key, value: now),
            );
      }

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(ledger.entries, isEmpty);
    },
  );

  test(
    'a cancelled cleanup leaves the health check on its own schedule',
    () async {
      await savePolicy(
        retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
      );
      final cancelledAt = DateTime.now().millisecondsSinceEpoch.toString();
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: cleanupLastRunKey('a'),
              value: cancelledAt,
            ),
          );

      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a']);
      expect(await preference(cleanupLastRunKey('a')), cancelledAt);
      expect(
        int.tryParse(await preference(checkLastRunKey('a')) ?? ''),
        isNotNull,
      );
      expect(ledger.entries.single.title, 'Maintenance completed');
      expect(ledger.entries.single.detail, 'Health check passed.');
    },
  );

  test('two passes at once run the cleanup once', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );

    await Future.wait([
      runner.evaluateMaintenance(),
      runner.evaluateMaintenance(),
    ]);

    expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
    expect(ledger.entries, hasLength(1));
  });

  test('a due repository checks, forgets and prunes, then records one '
      'success', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );

    await runner.evaluateMaintenance();

    expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
    expect(
      int.tryParse(await preference('maintenance_last_check::a') ?? ''),
      isNotNull,
    );
    expect(ledger.entries, hasLength(1));
    final entry = ledger.entries.single;
    expect(entry.repositoryId, 'a');
    expect(entry.kind, 'maintenance');
    expect(entry.status, 'success');
    expect(entry.title, 'Maintenance completed');
    expect(entry.detail, 'Health check passed. Removed 2 old versions.');
  });

  test('the legacy autoPrune key never enables cleanup', () async {
    await database
        .into(database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: 'sync_policy::a',
            value: jsonEncode({
              'mode': 'backup',
              'trigger': 'scheduled',
              'retention': {'autoPrune': true, 'autoCheck': false},
            }),
          ),
        );

    await runner.evaluateMaintenance();

    expect(behaviour.calls, isEmpty);
    expect(ledger.entries, isEmpty);
  });

  test('a manual trigger is skipped', () async {
    await savePolicy(
      trigger: SyncTrigger.manual,
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );

    await runner.evaluateMaintenance();

    expect(behaviour.calls, isEmpty);
    expect(ledger.entries, isEmpty);
  });

  test('blocked device conditions run nothing and write nothing', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );
    conditions.reason = 'battery below 20%';

    await runner.evaluateMaintenance();

    expect(behaviour.calls, isEmpty);
    expect(await preference('maintenance_last_check::a'), isNull);
    expect(ledger.entries, isEmpty);
  });

  test('a cancelled check writes nothing and keeps its cleanup for the '
      'next run', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );
    behaviour.checkError = const FfiException('stopped', code: 'CANCELLED');

    await runner.evaluateMaintenance();

    expect(behaviour.calls, ['check /a a']);
    expect(await preference('maintenance_last_check::a'), isNull);
    expect(ledger.entries, isEmpty);
  });

  test('unlock runs as a cancellable job under the unlock kind', () async {
    final future = runner.unlockRepository(
      repository,
      removeAll: true,
      confirm: true,
    );
    final job = runner.currentJob.value;
    expect(job, isNotNull);
    expect(job!.kind, MaintenanceJobKind.unlock);
    expect(job.cancellable, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 1));

    await runner.cancelCurrent();
    expect(behaviour.calls, contains('cancel unlock'));
    expect(await future, 2);
    expect(runner.currentJob.value, isNull);
  });

  test(
    'a failing check still cleans up and is recorded as a failure',
    () async {
      await savePolicy(
        retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
      );
      behaviour.checkError = const FfiException('boom');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(
        int.tryParse(await preference('maintenance_last_check::a') ?? ''),
        isNotNull,
      );
      expect(ledger.entries, hasLength(1));
      final entry = ledger.entries.single;
      expect(entry.status, 'error');
      expect(entry.title, 'Maintenance failed');
      expect(entry.detail, 'boom');
    },
  );

  group('cleanup waits for backups of the same storage (208-210)', () {
    late Set<String> busy;

    setUp(() {
      busy = <String>{};
      runner = MaintenanceRunner(
        database: database,
        syncPolicyService: policies,
        repositoryConfigService: _Configs(const [repository]),
        sessions: SelectedRepositorySessionFacade(
          _Shared(behaviour),
          _Configs(const [repository]),
        ),
        activityLedger: ledger,
        conditions: conditions,
        backupBusy: busy.contains,
      );
    });

    final cleanupPolicy = RetentionPolicy(autoCheck: true, autoCleanup: true);

    test(
      'waits for a manual backup, shows as waiting, runs after it',
      () async {
        await savePolicy(retention: cleanupPolicy);
        busy.add('a');

        await runner.evaluateMaintenance();

        expect(behaviour.calls, isEmpty);
        expect(await preference('maintenance_last_check::a'), isNull);
        expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

        busy.clear();
        await runner.evaluateMaintenance();

        expect(behaviour.calls, [
          'check /a a',
          'forget /a a',
          'prune /a a 5',
        ]);
        expect(runner.waitingCleanups.value, isEmpty);
      },
    );

    Future<void> syncOfA(String status) {
      return database
          .into(database.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              id: 'job-$status',
              repositoryId: 'a',
              status: drift.Value(status),
              createdAt: 0,
            ),
          );
    }

    test('a running sync of its storage holds the cleanup, which runs after '
        'it', () async {
      await savePolicy(retention: cleanupPolicy);
      await syncOfA('active');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

      await (database.delete(database.syncJobs)).go();
      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    // A queued or paused sync holds nothing.
    for (final status in ['queued', 'paused']) {
      test('a $status sync of its storage does not hold the cleanup', () async {
        await savePolicy(retention: cleanupPolicy);
        await syncOfA(status);

        await runner.evaluateMaintenance();

        expect(behaviour.calls, [
          'check /a a',
          'forget /a a',
          'prune /a a 5',
        ]);
        expect(runner.waitingCleanups.value, isEmpty);

        await (database.delete(database.syncJobs)).go();
      });
    }

    test('another storage does not hold a cleanup back', () async {
      await savePolicy(retention: cleanupPolicy);
      busy.add('other');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test('a check-only schedule waits without showing a cleanup', () async {
      await savePolicy(
        retention: const RetentionPolicy(autoCheck: true, autoCleanup: false),
      );
      busy.add('a');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test('cancelling a waiting cleanup drops it and makes it due one '
        'interval later', () async {
      await savePolicy(retention: cleanupPolicy);
      busy.add('a');
      await runner.evaluateMaintenance();
      expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

      await runner.cancelWaitingCleanup(repository);

      expect(runner.waitingCleanups.value, isEmpty);
      final last = int.parse((await preference(cleanupLastRunKey('a')))!);
      expect(
        DateTime.now().millisecondsSinceEpoch - last,
        lessThan(const Duration(minutes: 1).inMilliseconds),
      );
      // Only the cleanup moved: the health check keeps its own time.
      expect(await preference(checkLastRunKey('a')), isNull);

      // Still busy, but not due: nothing is queued again until the interval
      // passes.
      await runner.evaluateMaintenance();
      expect(runner.waitingCleanups.value, isEmpty);
      // The health check never ran, so it is due; the skipped cleanup is not.
      busy.clear();
      await runner.evaluateMaintenance();
      expect(behaviour.calls, ['check /a a']);
    });

    // × on a cleanup that has just started stops it. Its
    // health check writes nothing, and the cleanup is skipped one interval.
    test('cancelling a cleanup that has just started stops it and skips it '
        'one interval', () async {
      await savePolicy(retention: cleanupPolicy);
      behaviour.forgetGate = Completer<void>();
      final pass = runner.evaluateMaintenance();
      await _until(() => behaviour.calls.contains('forget /a a'));

      await runner.cancelWaitingCleanup(repository);
      await pass;

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'cancel forget']);
      expect(runner.currentJob.value, isNull);
      expect(runner.waitingCleanups.value, isEmpty);
      // The check finished before the Cancel, so its time and result stand.
      expect(await preference(checkLastRunKey('a')), isNotNull);
      final last = int.parse((await preference(cleanupLastRunKey('a')))!);
      expect(
        DateTime.now().millisecondsSinceEpoch - last,
        lessThan(const Duration(minutes: 1).inMilliseconds),
      );
      expect(ledger.entries.map((e) => e.detail), ['Health check passed.']);

      // Nothing is due again until the cleanup interval passes.
      behaviour.calls.clear();
      await runner.evaluateMaintenance();
      expect(behaviour.calls, isEmpty);
    });

    test('a Cancel during a pass does not bring the row back', () async {
      await savePolicy(retention: cleanupPolicy);
      late MaintenanceRunner racing;
      Future<void>? cancelling;
      racing = MaintenanceRunner(
        database: database,
        syncPolicyService: policies,
        repositoryConfigService: _Configs(const [repository]),
        sessions: SelectedRepositorySessionFacade(
          _Shared(behaviour),
          _Configs(const [repository]),
        ),
        activityLedger: ledger,
        conditions: conditions,
        // The user presses Cancel while the pass is still reading state.
        backupBusy: (_) {
          cancelling ??= racing.cancelWaitingCleanup(repository);
          return true;
        },
      );

      await racing.evaluateMaintenance();
      await cancelling;

      expect(racing.waitingCleanups.value, isEmpty);
      expect(behaviour.calls, isEmpty);
      expect(await preference(cleanupLastRunKey('a')), isNotNull);
    });
  });

  group('the backup slot and the backup rules (221, 222)', () {
    var slotHeld = false;
    final cleanupPolicy = RetentionPolicy(autoCheck: true, autoCleanup: true);

    setUp(() {
      slotHeld = false;
      runner = MaintenanceRunner(
        database: database,
        syncPolicyService: policies,
        repositoryConfigService: _Configs(const [repository]),
        sessions: SelectedRepositorySessionFacade(
          _Shared(behaviour),
          _Configs(const [repository]),
        ),
        activityLedger: ledger,
        conditions: conditions,
        backupSlotBusy: () => slotHeld,
      );
    });

    /// A sync job of another storage, as a scheduled backup or folder sync.
    Future<void> activeSyncOfOtherStorage(String mode) async {
      await database
          .into(database.syncJobs)
          .insert(
            SyncJobsCompanion.insert(
              id: 'job-$mode',
              repositoryId: 'other',
              syncMode: drift.Value(mode),
              triggerType: const drift.Value('scheduled'),
              status: const drift.Value('active'),
              createdAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
    }

    test('a cleanup of another storage waits while a manual backup holds the '
        'slot, and runs after it', () async {
      await savePolicy(retention: cleanupPolicy);
      slotHeld = true;

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

      slotHeld = false;
      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test('a scheduled backup of another storage holds the slot', () async {
      await savePolicy(retention: cleanupPolicy);
      await activeSyncOfOtherStorage('backup');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);
    });

    test('a folder sync of another storage takes no slot', () async {
      await savePolicy(retention: cleanupPolicy);
      await activeSyncOfOtherStorage('oneWay');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test('a cleanup the backup rules hold back shows no row, even while a '
        'backup holds the slot', () async {
      await savePolicy(retention: cleanupPolicy);
      slotHeld = true;
      conditions.reason = 'battery below 20%';

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test(
      'a list-only pass shows the waiting cleanup and runs nothing',
      () async {
        await savePolicy(retention: cleanupPolicy);
        slotHeld = true;

        await runner.evaluateMaintenance(listOnly: true);

        expect(behaviour.calls, isEmpty);
        expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

        slotHeld = false;
        await runner.evaluateMaintenance(listOnly: true);

        expect(behaviour.calls, isEmpty);
        expect(runner.waitingCleanups.value, isEmpty);
      },
    );
  });

  group('the phone cleanup holds the shared backup slot', () {
    var slotHeld = false;
    var slotBlocked = false;
    final acquired = <String>[];
    final released = <String>[];
    final cleanupPolicy = RetentionPolicy(autoCheck: true, autoCleanup: true);

    setUp(() {
      slotHeld = false;
      slotBlocked = false;
      acquired.clear();
      released.clear();
      runner = MaintenanceRunner(
        database: database,
        syncPolicyService: policies,
        repositoryConfigService: _Configs(const [repository]),
        sessions: SelectedRepositorySessionFacade(
          _Shared(behaviour),
          _Configs(const [repository]),
        ),
        activityLedger: ledger,
        conditions: conditions,
        acquireSlot: (owner) {
          if (slotBlocked) return false;
          acquired.add(owner);
          slotHeld = true;
          return true;
        },
        releaseSlot: (owner) {
          released.add(owner);
          slotHeld = false;
        },
      );
    });

    test('the cleanup holds the slot while its steps run and releases it '
        'after', () async {
      await savePolicy(retention: cleanupPolicy);
      behaviour.forgetGate = Completer<void>();
      final pass = runner.evaluateMaintenance();
      await _until(() => behaviour.calls.contains('forget /a a'));

      expect(slotHeld, isTrue);
      expect(acquired, ['maintenance:a']);

      behaviour.forgetGate!.complete();
      await pass;

      expect(slotHeld, isFalse);
      expect(released, ['maintenance:a']);
      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
    });

    test('a cleanup finds the slot taken by a backup: it waits and runs '
        'nothing', () async {
      await savePolicy(retention: cleanupPolicy);
      slotBlocked = true;

      await runner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(released, isEmpty);
      expect(runner.waitingCleanups.value.map((r) => r.id), ['a']);

      slotBlocked = false;
      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a a', 'forget /a a', 'prune /a a 5']);
      expect(runner.waitingCleanups.value, isEmpty);
    });

    test('a scheduler that refuses the slot with BACKUP_BUSY shows the '
        'cleanup as waiting, without failing the pass', () async {
      final busyRunner = MaintenanceRunner(
        database: database,
        syncPolicyService: policies,
        repositoryConfigService: _Configs(const [repository]),
        sessions: SelectedRepositorySessionFacade(
          _Shared(behaviour),
          _Configs(const [repository]),
        ),
        activityLedger: ledger,
        conditions: conditions,
        acquireSlot: (_) => throw const SchedulerException(
          'a backup is already running',
          code: SchedulerErrorCodes.backupBusy,
        ),
        releaseSlot: released.add,
      );
      await savePolicy(retention: cleanupPolicy);

      await busyRunner.evaluateMaintenance();

      expect(behaviour.calls, isEmpty);
      expect(released, isEmpty);
      expect(busyRunner.waitingCleanups.value.map((r) => r.id), ['a']);
    });

    test('a failing health check still releases the slot', () async {
      await savePolicy(retention: cleanupPolicy);
      behaviour.checkError = const FfiException('repo is damaged');

      await runner.evaluateMaintenance();

      expect(released, ['maintenance:a']);
      expect(slotHeld, isFalse);
    });

    // × during the health check lets it finish and skips the
    // cleanup step. The check keeps its time and its result is recorded.
    test('cancelling a waiting cleanup during the health check lets the '
        'check finish and skips the cleanup', () async {
      await savePolicy(retention: cleanupPolicy);
      behaviour.checkGate = Completer<void>();
      final pass = runner.evaluateMaintenance();
      await _until(() => behaviour.calls.contains('check /a a'));

      await runner.cancelWaitingCleanup(repository);
      behaviour.checkGate!.complete();
      await pass;

      expect(behaviour.calls, ['check /a a']);
      expect(await preference(checkLastRunKey('a')), isNotNull);
      expect(await preference(cleanupLastRunKey('a')), isNotNull);
      expect(ledger.entries.map((e) => e.detail), ['Health check passed.']);
      expect(released, ['maintenance:a']);
      expect(runner.currentJob.value, isNull);
    });
  });
}
