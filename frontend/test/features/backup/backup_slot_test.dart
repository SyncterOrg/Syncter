import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

import '../../support/fake_scheduler_ffi.dart';

const _repo = RepositoryConfig(id: 'repo-1', name: 'Home', path: '/r');

class _FakeRepo implements FFIRepository {
  Future<Map<String, dynamic>> Function(BackupRequest)? onBackup;
  Future<BackupProgress> Function()? onProgress;
  final requests = <BackupRequest>[];
  Completer<Map<String, dynamic>> gate = Completer();
  bool ignoreCancel = false;

  @override
  Future<BackupResult> backup(BackupRequest request) async {
    requests.add(request);
    return BackupResult.fromData(
      await (onBackup?.call(request) ?? gate.future),
    );
  }

  @override
  Future<bool> cancelBackup() async {
    if (ignoreCancel || gate.isCompleted) return false;
    gate.completeError(
      const FfiException('backup cancelled', code: 'CANCELLED'),
    );
    return true;
  }

  @override
  Future<BackupProgress> getBackupProgress() async =>
      onProgress?.call() ?? const BackupProgress();

  @override
  Future<void> disconnect() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  final FFIRepository repo;
  _FakeFacade(this.repo);

  int connectCalls = 0;
  Completer<void>? connectGate;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async {
    connectCalls++;
    await connectGate?.future;
    return ConnectedSelectedRepository(
      repository: repository,
      ffiRepository: repo,
      effectiveRemote: 'local',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Quiet implements LocalNotificationService, ActivityLedgerService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Fails the first progress notification with an error nobody expected.
class _FailsOnce extends _Quiet {
  bool failed = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #showProgress && !failed) {
      failed = true;
      return Future<void>.error(StateError('unexpected'));
    }
    return Future<void>.value();
  }
}

class _Repositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [_repo];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _until(bool Function() condition, {int tries = 1000}) async {
  for (var i = 0; i < tries && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition never became true');
}

void main() {
  late AppDatabase database;
  late _FakeRepo repo;
  late _FakeFacade facade;
  late FakeSchedulerFfi schedulerFfi;
  late ProviderContainer container;
  late Duration previousRetryInterval;
  late bool slotBusy;
  late String? busyOwnerJobId;
  late LocalNotificationService notifications;

  setUp(() {
    previousRetryInterval = backupSlotRetryInterval;
    backupSlotRetryInterval = const Duration(milliseconds: 5);
    database = AppDatabase.test(NativeDatabase.memory());
    repo = _FakeRepo();
    facade = _FakeFacade(repo);
    slotBusy = false;
    busyOwnerJobId = 'scheduled-1';
    schedulerFfi = FakeSchedulerFfi()
      ..on('SyncterSchedulerAcquireBackupSlot', (input) {
        final json = decodeSchedulerInput(input)!;
        final jobId = json['jobId'] as String;
        if (slotBusy) {
          return schedulerError(
            'BACKUP_BUSY',
            message: 'a backup is already running',
            data: {
              'owner': {
                'kind': 'scheduled',
                'jobId': busyOwnerJobId,
                'acquiredAt': 0,
              },
            },
          );
        }
        return schedulerOk({
          'acquired': true,
          'owner': {'kind': 'manual', 'jobId': jobId, 'acquiredAt': 1},
        });
      })
      ..on('SyncterSchedulerReleaseBackupSlot', (input) {
        final json = decodeSchedulerInput(input)!;
        return schedulerOk({'released': true, 'jobId': json['jobId']});
      })
      ..on('SyncterCancelBackupJob', (_) {
        if (repo.requests.isEmpty) {
          return schedulerError('NOT_RUNNING');
        }
        unawaited(repo.cancelBackup());
        return schedulerOk({'cancelled': true});
      });
    final quiet = _Quiet();
    notifications = quiet;
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(schedulerFfi),
        ),
        localNotificationServiceProvider.overrideWith((_) => notifications),
        activityLedgerServiceProvider.overrideWithValue(quiet),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
      ],
    );
  });

  tearDown(() async {
    backupSlotRetryInterval = previousRetryInterval;
    container.dispose();
    await database.close();
  });

  BackupQueueController controller() =>
      container.read(backupQueueControllerProvider.notifier);
  BackupQueueJob job(String id) => container
      .read(backupQueueControllerProvider)
      .jobs
      .firstWhere((j) => j.id == id);

  const request = BackupRequest(
    sources: ['/Users/me/Documents'],
    backupId: 'pw',
  );

  test('a system that refuses notifications does not stop backups', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var refused = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'show') return true;
      refused++;
      throw PlatformException(code: 'invalid_icon');
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    MacOSFlutterLocalNotificationsPlugin.registerWith();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    notifications = LocalNotificationService();
    repo.onBackup = (_) async => {'snapshot_id': '', 'tree_by_path': {}};

    final first = await controller().enqueue(request, repository: _repo);
    await _until(() => job(first).isTerminal);
    expect(job(first).status, BackupQueueJobStatus.succeeded);
    final second = await controller().enqueue(
      const BackupRequest(sources: ['/Users/me/Pictures'], backupId: 'pw'),
      repository: _repo,
    );
    await _until(() => job(second).isTerminal);
    expect(job(second).status, BackupQueueJobStatus.succeeded);
    expect(refused, greaterThan(0));
  });

  test('an unexpected error in one backup leaves the queue usable', () async {
    final failing = _FailsOnce();
    notifications = failing;
    repo.onBackup = (_) async => {'snapshot_id': '', 'tree_by_path': {}};
    final errors = <Object>[];
    late String second;
    await runZonedGuarded(() async {
      await controller().enqueue(request, repository: _repo);
      await _until(() => failing.failed && errors.isNotEmpty);
      second = await controller().enqueue(
        const BackupRequest(sources: ['/Users/me/Pictures'], backupId: 'pw'),
        repository: _repo,
      );
      await _until(() => job(second).isTerminal);
    }, (error, _) => errors.add(error));
    expect(job(second).status, BackupQueueJobStatus.succeeded);
  });

  test(
    'acquires before the engine call, passes job_id, releases on success',
    () async {
      repo.onBackup = (_) async => {'snapshot_id': '', 'tree_by_path': {}};
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => job(id).status == BackupQueueJobStatus.succeeded);

      final acquire = schedulerFfi
          .callsFor('SyncterSchedulerAcquireBackupSlot')
          .single;
      expect(decodeSchedulerInput(acquire.input), {'jobId': id, 'wait_ms': 0});
      expect(repo.requests, hasLength(1));
      expect(repo.requests.single.jobId, id);
      expect(repo.requests.single.toMap()['job_id'], id);
      final release = schedulerFfi
          .callsFor('SyncterSchedulerReleaseBackupSlot')
          .single;
      expect(decodeSchedulerInput(release.input), {'jobId': id});

      final exports = schedulerFfi.calls.map((call) => call.export).toList();
      expect(
        exports.indexOf('SyncterSchedulerAcquireBackupSlot'),
        lessThan(exports.indexOf('SyncterSchedulerReleaseBackupSlot')),
      );
    },
  );

  test('releases the slot when the engine backup fails', () async {
    repo.onBackup = (_) async =>
        throw const FfiException('wrong password', code: 'WRONG_PASSWORD');
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => job(id).status == BackupQueueJobStatus.failed);

    expect(
      schedulerFfi.callsFor('SyncterSchedulerAcquireBackupSlot'),
      hasLength(1),
    );
    expect(
      schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot'),
      hasLength(1),
    );
  });

  test('cancel uses job-scoped cancel and releases the slot', () async {
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => repo.requests.length == 1);

    controller().cancel(id);
    await _until(() => job(id).isTerminal);
    await _until(
      () =>
          schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot').isNotEmpty,
    );

    expect(job(id).status, BackupQueueJobStatus.cancelled);
    final cancel = schedulerFfi.callsFor('SyncterCancelBackupJob').first;
    expect(decodeSchedulerInput(cancel.input), {'jobId': id});
    expect(
      schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot').single,
      isNotNull,
    );
  });

  test('a manual backup waits queued while BACKUP_BUSY and resumes', () async {
    repo.onBackup = (_) async => {'snapshot_id': '', 'tree_by_path': {}};
    slotBusy = true;
    final id = await controller().enqueue(request, repository: _repo);
    await _until(
      () =>
          schedulerFfi.callsFor('SyncterSchedulerAcquireBackupSlot').length >=
          2,
    );
    expect(job(id).status, BackupQueueJobStatus.queued);
    expect(job(id).attempt, 0);
    expect(job(id).error, isNull);
    expect(facade.connectCalls, 0);
    expect(repo.requests, isEmpty);
    expect(schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot'), isEmpty);

    slotBusy = false;
    await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
    expect(repo.requests, hasLength(1));
    expect(repo.requests.single.jobId, id);
    expect(
      schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot'),
      hasLength(1),
    );
  });

  test('cancel while waiting for the slot makes no engine call', () async {
    slotBusy = true;
    final id = await controller().enqueue(request, repository: _repo);
    await _until(
      () =>
          schedulerFfi.callsFor('SyncterSchedulerAcquireBackupSlot').isNotEmpty,
    );
    controller().cancel(id);
    await _until(() => job(id).isTerminal);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(job(id).status, BackupQueueJobStatus.cancelled);
    expect(facade.connectCalls, 0);
    expect(repo.requests, isEmpty);
    expect(schedulerFfi.callsFor('SyncterCancelBackupJob'), isEmpty);
    expect(schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot'), isEmpty);
  });

  test(
    'pause while waiting for the slot keeps it queued and starts nothing',
    () async {
      slotBusy = true;
      final id = await controller().enqueue(request, repository: _repo);
      await _until(
        () => schedulerFfi
            .callsFor('SyncterSchedulerAcquireBackupSlot')
            .isNotEmpty,
      );
      controller().pause(id);
      await _until(() => job(id).isPaused);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(facade.connectCalls, 0);
      expect(repo.requests, isEmpty);
      expect(
        schedulerFfi.callsFor('SyncterSchedulerReleaseBackupSlot'),
        isEmpty,
      );
    },
  );

  test(
    'progress from another job is never attributed to the manual job',
    () async {
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => job(id).status == BackupQueueJobStatus.archiving);

      repo.onProgress = () async => const BackupProgress(
        running: true,
        percentDone: 0.9,
        filesDone: 90,
        totalFiles: 100,
        jobId: 'scheduled-1',
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(job(id).progress.percentDone, isNot(0.9));
      expect(job(id).progress.filesDone, isNot(90));

      repo.onProgress = () async => BackupProgress(
        running: true,
        percentDone: 0.4,
        filesDone: 40,
        totalFiles: 100,
        jobId: id,
      );
      await _until(() => job(id).progress.percentDone == 0.4, tries: 1200);
      expect(job(id).progress.filesDone, 40);
    },
  );
}
