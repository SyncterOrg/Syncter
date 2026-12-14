import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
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
    String password, {
    bool readData = false,
  }) async {
    behaviour.calls.add('check $path $password');
    final error = behaviour.checkError;
    if (error != null) throw error;
    return behaviour.checkResult;
  }

  @override
  Future<Map<String, dynamic>> forgetByPolicy({
    required String password,
    required Map<String, dynamic> policy,
    Map<String, bool>? groupBy,
    bool dryRun = false,
  }) async {
    behaviour.calls.add('forget $path $password');
    return {
      'removed': <String>['a', 'b'],
    };
  }

  @override
  Future<void> prune(
    String password,
    String unusedPercent, {
    bool dryRun = false,
    bool repackCacheableOnly = false,
    bool repackUncompressed = false,
    int maxRepackBytes = 0,
    int smallPackBytes = 0,
  }) async => behaviour.calls.add('prune $path $password $unusedPercent');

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
    password: 'pa',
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

  test('a repository checked within its interval runs nothing', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );
    await database
        .into(database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: 'maintenance_last_check::a',
            value: DateTime.now().millisecondsSinceEpoch.toString(),
          ),
        );

    await runner.evaluateMaintenance();

    expect(behaviour.calls, isEmpty);
    expect(ledger.entries, isEmpty);
  });

  test('a due repository checks, forgets and prunes, then records one '
      'success', () async {
    await savePolicy(
      retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
    );

    await runner.evaluateMaintenance();

    expect(behaviour.calls, ['check /a pa', 'forget /a pa', 'prune /a pa 5']);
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
    conditions.reason = 'waiting for a charger';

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

    expect(behaviour.calls, ['check /a pa']);
    expect(await preference('maintenance_last_check::a'), isNull);
    expect(ledger.entries, isEmpty);
  });

  test(
    'a failing check still cleans up and is recorded as a failure',
    () async {
      await savePolicy(
        retention: const RetentionPolicy(autoCheck: true, autoCleanup: true),
      );
      behaviour.checkError = const FfiException('boom');

      await runner.evaluateMaintenance();

      expect(behaviour.calls, ['check /a pa', 'forget /a pa', 'prune /a pa 5']);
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
}
