import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/scheduler_transport.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/data/pending_backup_store.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_metadata_cache_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/notification_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/permissions/domain/notification_permission.dart';
import 'package:syncter/src/features/sync/application/sync_job_queue.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../support/fake_scheduler_ffi.dart';

const _repo = RepositoryConfig(id: 'repo-1', name: 'Home', path: '/r');

/// A repository whose backup runs [onBackup]; cancelBackup ends a backup
/// blocked on [gate] the way the engine does.
class _FakeRepo implements FFIRepository {
  Future<Map<String, dynamic>> Function(BackupRequest)? onBackup;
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
  Future<BackupProgress> getBackupProgress() async => const BackupProgress();

  @override
  Future<void> disconnect() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  final FFIRepository repo;
  _FakeFacade(this.repo);

  Completer<void>? connectGate;
  bool connecting = false;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async {
    connecting = true;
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

/// Every method of these returns `Future<void>`.
class _Quiet implements LocalNotificationService, ActivityLedgerService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Keeps what the phone shows, by notification id.
class _Screen extends LocalNotificationService {
  final shown = <int, String>{};
  final payloads = <String?>[];

  @override
  Future<void> cancel(int id) async => shown.remove(id);

  @override
  Future<void> showQueued({
    required int notificationId,
    required String title,
    required String body,
  }) async => shown[notificationId] = title;

  @override
  Future<void> showProgress({
    required int notificationId,
    required String title,
    required String body,
  }) async => shown[notificationId] = title;

  @override
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    shown[notificationId] = title;
    payloads.add(payload);
  }
}

class _Repositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [_repo];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFolderPermissions extends FolderPermissionService {
  // ignore: use_super_parameters
  _FakeFolderPermissions(AppDatabase database)
    : super(database, platform: TargetPlatform.iOS);

  final beginCalls = <String>[];
  final endCalls = <String>[];
  final results = <IcloudDownloadResult>[];
  Completer<void>? downloadStarted;
  Completer<IcloudDownloadResult>? downloadGate;
  Object? downloadError;
  bool cancelCalled = false;

  @override
  Future<bool> beginAccess(String path) async {
    // The system answers later, as a platform channel does.
    await Future<void>.delayed(const Duration(milliseconds: 1));
    beginCalls.add(path);
    return true;
  }

  @override
  Future<void> endAccess(String path) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    endCalls.add(path);
  }

  @override
  Future<IcloudDownloadResult> downloadIcloudItems(
    List<String> paths, {
    bool placeholdersOnly = false,
  }) async {
    final started = downloadStarted;
    if (started != null && !started.isCompleted) started.complete();
    final failure = downloadError;
    if (failure != null) throw failure;
    final gate = downloadGate;
    if (gate != null) return gate.future;
    if (results.isNotEmpty) return results.removeAt(0);
    return const IcloudDownloadResult.none();
  }

  @override
  Future<void> cancelIcloudDownload() async {
    cancelCalled = true;
    final gate = downloadGate;
    if (gate != null && !gate.isCompleted) {
      gate.complete(
        const IcloudDownloadResult(
          total: 2,
          downloaded: 1,
          failedPaths: [],
          cancelled: true,
        ),
      );
    }
  }
}

class _FailingStore implements RepositoryMetadataStore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('database is locked');
}

/// Fails the next [failRemoves] removes, as a write that hits a locked database.
class _FlakyPendingStore extends PendingBackupStore {
  _FlakyPendingStore(super.database);

  int failRemoves = 0;

  @override
  Future<void> remove(String id) async {
    if (failRemoves > 0) {
      failRemoves--;
      throw StateError('write failed');
    }
    return super.remove(id);
  }
}

class _FakeNotificationPermissions extends NotificationPermissionService {
  // ignore: use_super_parameters
  _FakeNotificationPermissions(AppDatabase database)
    : super(database, platform: TargetPlatform.android);

  int requests = 0;
  NotificationPermissionState state = NotificationPermissionState.notAsked;

  @override
  Future<NotificationPermissionStatus> status() async =>
      NotificationPermissionStatus(state);

  @override
  Future<NotificationPermissionStatus> request() async {
    requests++;
    state = NotificationPermissionState.refused;
    return NotificationPermissionStatus(state);
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition never became true');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late _FakeRepo repo;
  late FakeSchedulerFfi schedulerFfi;
  late ProviderContainer container;
  late _FakeFolderPermissions folderPermissions;
  late _FakeNotificationPermissions notificationPermissions;
  late _FlakyPendingStore pendingStore;
  late _Screen screen;

  setUp(() {
    screen = _Screen();
    database = AppDatabase.test(NativeDatabase.memory());
    repo = _FakeRepo();
    pendingStore = _FlakyPendingStore(database);
    folderPermissions = _FakeFolderPermissions(database);
    notificationPermissions = _FakeNotificationPermissions(database);
    schedulerFfi = FakeSchedulerFfi()
      ..on(
        'SyncterSchedulerAcquireBackupSlot',
        (_) => schedulerOk({
          'acquired': true,
          'owner': {'kind': 'manual', 'jobId': 'job', 'acquiredAt': 0},
        }),
      )
      ..on(
        'SyncterSchedulerReleaseBackupSlot',
        (input) => schedulerOk({
          'released': true,
          'jobId': decodeSchedulerInput(input)?['jobId'] ?? '',
        }),
      )
      ..on('SyncterCancelBackupJob', (_) {
        if (repo.requests.isEmpty) {
          return schedulerError('NOT_RUNNING');
        }
        unawaited(repo.cancelBackup());
        return schedulerOk({'cancelled': true});
      });
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        pendingBackupStoreProvider.overrideWithValue(pendingStore),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _FakeFacade(repo),
        ),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(schedulerFfi),
        ),
        localNotificationServiceProvider.overrideWithValue(screen),
        activityLedgerServiceProvider.overrideWithValue(_Quiet()),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
        folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        notificationPermissionServiceProvider.overrideWithValue(
          notificationPermissions,
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  BackupQueueController controller() =>
      container.read(backupQueueControllerProvider.notifier);
  BackupQueueJob job(String id) => container
      .read(backupQueueControllerProvider)
      .jobs
      .firstWhere((j) => j.id == id);
  Future<List<PendingBackup>> pending() =>
      container.read(pendingBackupStoreProvider).load();
  const request = BackupRequest(
    sources: ['/Users/me/Documents'],
    backupId: 'repo-1',
  );

  test('a queued backup stored on disk has no password or browser token '
      'under any name', () async {
    final backupStore = container.read(pendingBackupStoreProvider);
    await backupStore.put(
      PendingBackup(
        id: 'pending',
        repositoryId: 'repo-1',
        request: request.copyWith(
          browserUploadSessionId: 'browser-upload-secret',
        ),
      ),
    );
    final row = await (database.select(
      database.appPreferences,
    )..where((t) => t.key.equals('backup_queue_pending_v1'))).getSingle();
    final decoded = jsonDecode(row.value);
    void check(Object? value, String path) {
      if (value is Map) {
        for (final entry in value.entries) {
          final key = '${entry.key}'.toLowerCase();
          for (final forbidden in ['password', 'token', 'key', 'secret']) {
            expect(
              key.contains(forbidden),
              isFalse,
              reason: '$path.${entry.key} leaks a $forbidden field',
            );
          }
          check(entry.value, '$path.${entry.key}');
        }
      } else if (value is List) {
        for (var i = 0; i < value.length; i++) {
          check(value[i], '$path[$i]');
        }
      } else if (value is String) {
        expect(value, isNot(contains('pw')), reason: '$path leaks password');
        expect(
          value,
          isNot(contains('browser-upload-secret')),
          reason: '$path leaks the browser upload session',
        );
      }
    }

    check(decoded, r'backup_queue_pending_v1');
    expect(row.value, isNot(contains('browser_upload_session_id')));
    expect(row.value, isNot(contains('browser-upload-secret')));
  });

  test(
    'cancelling a running backup stops it and forgets it for resume',
    () async {
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => repo.requests.length == 1);
      final saved = await pending();
      expect(saved.single.id, id);
      expect(saved.single.toJson()['request'], isNot(contains('password')));

      controller().cancel(id);
      await _until(() => job(id).status == BackupQueueJobStatus.cancelled);
      await _until(() => job(id).isTerminal);
      expect(await pending(), isEmpty);
    },
  );

  test('a backup with skipped files is succeeded and exposes them', () async {
    repo.onBackup = (_) async => {
      'snapshot_id': '',
      'snapshot_skipped': true,
      'skipped_count': 2,
      'skipped': [
        {'path': '/data/locked', 'reason': 'permission'},
        {'path': '/data/open.db', 'reason': 'in_use'},
      ],
      'empty_sources': ['/data/empty'],
      'tree_by_path': {},
    };
    final job = await controller().runAndWait(request, repository: _repo);
    expect(job.status, BackupQueueJobStatus.succeeded);
    expect(job.errorMessage, isNull);
    expect(job.skippedCount, 2);
    expect(job.hasSkippedFiles, isTrue);
    expect(job.skipped.map((entry) => entry.path), [
      '/data/locked',
      '/data/open.db',
    ]);
    expect(job.skipped.first.reason, 'permission');
    expect(job.emptySources, ['/data/empty']);
  });

  test('unreadable or empty sources fail without automatic retries', () async {
    for (final code in ['SOURCE_UNREADABLE', 'SOURCE_EMPTY']) {
      repo.requests.clear();
      repo.onBackup = (_) async =>
          throw FfiException('backup stopped: $code', code: code);
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => job(id).status == BackupQueueJobStatus.failed);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(job(id).status, BackupQueueJobStatus.failed, reason: code);
      expect(job(id).attempt, 1, reason: code);
      expect(job(id).error, isA<FfiException>(), reason: code);
      expect((job(id).error! as FfiException).code, code);
      expect(repo.requests, hasLength(1), reason: code);
    }
  });

  test(
    'pausing a running backup keeps it for Resume and Cancel drops it',
    () async {
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => repo.requests.length == 1);

      controller().pause(id);
      await _until(() => job(id).isPaused);
      expect(job(id).isTerminal, isFalse);
      expect((await pending()).single.id, id);

      // Resume runs the backup again with the stored request.
      repo.gate = Completer<Map<String, dynamic>>();
      controller().resume(id);
      await _until(() => repo.requests.length == 2);
      expect(repo.requests.last.backupId, 'repo-1');
      expect(job(id).isPaused, isFalse);

      // Cancel now drops the running job and forgets it.
      controller().cancel(id);
      await _until(() => job(id).isTerminal);
      expect(job(id).isPaused, isFalse);
      expect(await pending(), isEmpty);
    },
  );

  test('a backup that finishes just as it is paused counts as done', () async {
    final finish = Completer<Map<String, dynamic>>();
    repo.onBackup = (_) => finish.future;
    repo.ignoreCancel = true;
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => repo.requests.length == 1);
    controller().pause(id);
    finish.complete(const {'success': true});
    await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
    expect(job(id).isPaused, isFalse);
    expect(job(id).isTerminal, isTrue);
    for (var i = 0; i < 200 && (await pending()).isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await pending(), isEmpty);
  });

  test('cancelling a backup while still connecting starts nothing', () async {
    final facade = _FakeFacade(repo);
    container.dispose();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
        schedulerTransportProvider.overrideWithValue(
          SchedulerTransport(schedulerFfi),
        ),
        localNotificationServiceProvider.overrideWithValue(_Quiet()),
        activityLedgerServiceProvider.overrideWithValue(_Quiet()),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
      ],
    );
    facade.connectGate = Completer<void>();
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => facade.connecting);
    controller().cancel(id);
    facade.connectGate!.complete();
    await _until(() => job(id).isTerminal);
    expect(job(id).status, BackupQueueJobStatus.cancelled);
    expect(repo.requests, isEmpty);
    for (var i = 0; i < 200 && (await pending()).isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await pending(), isEmpty);
  });

  test(
    'pausing a backup while still connecting keeps it paused without starting',
    () async {
      final facade = _FakeFacade(repo);
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
          schedulerTransportProvider.overrideWithValue(
            SchedulerTransport(schedulerFfi),
          ),
          localNotificationServiceProvider.overrideWithValue(_Quiet()),
          activityLedgerServiceProvider.overrideWithValue(_Quiet()),
          repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
        ],
      );
      facade.connectGate = Completer<void>();
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => facade.connecting);
      controller().pause(id);
      facade.connectGate!.complete();
      await _until(() => job(id).isPaused);
      expect(repo.requests, isEmpty);
      expect((await pending()).single.id, id);
    },
  );

  test(
    'cancelling a paused backup drops it and removes the pending record',
    () async {
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => repo.requests.length == 1);
      controller().pause(id);
      await _until(() => job(id).isPaused);

      controller().cancel(id);
      expect(job(id).isTerminal, isTrue);
      expect(job(id).isPaused, isFalse);
      await _until(() => repo.requests.length == 1);
      for (var i = 0; i < 100 && (await pending()).isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await pending(), isEmpty);
    },
  );

  test(
    'a paused backup resumes on the next launch through the pending record',
    () async {
      final store = container.read(pendingBackupStoreProvider);
      await store.put(
        PendingBackup(
          id: 'paused',
          repositoryId: 'repo-1',
          request: request.copyWith(backupId: ''),
        ),
      );
      await controller().resumeInterrupted();
      await _until(() => repo.requests.length == 1);
      expect(repo.requests.single.backupId, 'repo-1');
    },
  );

  test('the progress of a killed backup leaves the screen when it goes on '
      'under a new id', () async {
    await container
        .read(pendingBackupStoreProvider)
        .put(
          PendingBackup(id: 'killed', repositoryId: 'repo-1', request: request),
        );
    // A fixed number: the id must not change between two runs of the app.
    screen.shown[167938567] = 'Backing up Documents';

    await controller().resumeInterrupted();
    await _until(() => repo.requests.length == 1);

    expect(stableNotificationId('job:killed'), 167938567);
    expect(screen.shown.keys, isNot(contains(167938567)));
    expect(screen.shown, hasLength(1));
  });

  test('a tap on a failed backup names the backup', () async {
    repo.onBackup = (_) async =>
        throw const FfiException('wrong password', code: 'WRONG_PASSWORD');
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => job(id).status == BackupQueueJobStatus.failed);
    expect(screen.payloads, ['backup:repo-1']);
  });

  test('a temporary failure waits to retry; a permanent one fails', () async {
    repo.onBackup = (_) async => throw const FfiException(
      'dial tcp: lookup s3: no such host',
      code: 'BACKUP_ERROR',
      retryable: true,
    );
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => job(id).status == BackupQueueJobStatus.waitingToRetry);
    expect(job(id).attempt, 1);
    expect(
      job(id).retryAt!.difference(DateTime.now()).inSeconds,
      inInclusiveRange(25, 30),
    );
    expect(job(id).statusMessage, contains('Retrying automatically'));
    // Cancelling while it waits needs no engine.
    controller().cancel(id);
    expect(job(id).status, BackupQueueJobStatus.cancelled);

    repo.onBackup = (_) async =>
        throw const FfiException('wrong password', code: 'WRONG_PASSWORD');
    final failed = await controller().enqueue(request, repository: _repo);
    await _until(() => job(failed).status == BackupQueueJobStatus.failed);
  });

  test('a due retry reaches the engine again', () async {
    final previous = backupFirstRetryDelay;
    backupFirstRetryDelay = const Duration(milliseconds: 20);
    addTearDown(() => backupFirstRetryDelay = previous);
    repo.onBackup = (_) async {
      if (repo.requests.length == 1) {
        throw const FfiException(
          'dial tcp: lookup s3: no such host',
          code: 'BACKUP_ERROR',
          retryable: true,
        );
      }
      return {'success': true};
    };
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
    expect(repo.requests, hasLength(2));
  });

  test('a second equal backup joins the open one', () async {
    final first = await controller().enqueue(request, repository: _repo);
    final second = await controller().enqueue(request, repository: _repo);
    final waiting = controller().runAndWait(
      request.copyWith(skipIfUnchanged: true),
      repository: _repo,
    );
    expect(second, first);
    await _until(() => repo.requests.isNotEmpty);
    repo.gate.complete({'success': true});
    expect((await waiting).id, first);
    expect(repo.requests, hasLength(1));

    // Once it ended, the next one is a new backup.
    final next = await controller().enqueue(request, repository: _repo);
    expect(next, isNot(first));
    await _until(() => repo.requests.length == 2);
  });

  test('other folders are another backup', () async {
    final first = await controller().enqueue(request, repository: _repo);
    final second = await controller().enqueue(
      request.copyWith(sources: ['/Users/me/Pictures']),
      repository: _repo,
    );
    expect(second, isNot(first));
  });

  test('pausing a backup that waits in the queue ends its wait', () async {
    await controller().enqueue(
      request.copyWith(sources: ['/Users/me/Pictures']),
      repository: _repo,
    );
    await _until(() => repo.requests.length == 1);
    final waiting = controller().runAndWait(request, repository: _repo);
    await _until(
      () => container.read(backupQueueControllerProvider).jobs.length == 2,
    );
    final id = container.read(backupQueueControllerProvider).jobs.last.id;
    final ended = expectLater(
      waiting,
      throwsA(isA<BackupPausedException>().having((e) => e.jobId, 'jobId', id)),
    );
    controller().pause(id);
    await ended;
  });

  test(
    'a local step that fails after the upload does not fail the backup',
    () async {
      final failing = ProviderContainer(
        parent: container,
        overrides: [
          repositoryMetadataStoreProvider.overrideWithValue(_FailingStore()),
          backupQueueControllerProvider.overrideWith(BackupQueueController.new),
        ],
      );
      addTearDown(failing.dispose);
      repo.onBackup = (_) async => {'success': true, 'snapshot_id': 'snap-1'};
      final done = await failing
          .read(backupQueueControllerProvider.notifier)
          .runAndWait(request, repository: _repo);
      expect(done.status, BackupQueueJobStatus.succeeded);
      expect(done.snapshotId, 'snap-1');
      expect(repo.requests, hasLength(1));
    },
  );

  group('the job row of a paused backup', () {
    Future<String> rowStatus() async =>
        (await database.select(database.syncJobs).get()).single.status;

    Future<void> untilRow(String status) async {
      for (var i = 0; i < 400 && await rowStatus() != status; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await rowStatus(), status);
    }

    Future<String> pauseRunning() async {
      await container
          .read(syncPolicyServiceProvider)
          .savePolicy('repo-1', SyncPolicy(syncSources: request.sources));
      final run = container
          .read(syncJobQueueProvider)
          .triggerManualJob(repositoryId: 'repo-1');
      await _until(() => repo.requests.length == 1);
      final id = container.read(backupQueueControllerProvider).jobs.single.id;
      controller().pause(id);
      expect((await run).status, SyncJobStatus.paused);
      repo.gate = Completer<Map<String, dynamic>>();
      return id;
    }

    test('is done once the resumed backup ends', () async {
      controller().resume(await pauseRunning());
      await untilRow('active');
      await _until(() => repo.requests.length == 2);
      repo.gate.complete({'success': true});
      await untilRow('done');
    });

    test('is cancelled with it', () async {
      controller().cancel(await pauseRunning());
      await untilRow('cancelled');
    });

    test('runs on when the person backs up again', () async {
      await pauseRunning();
      repo.onBackup = (_) async => {'success': true};
      final again = await container
          .read(syncJobQueueProvider)
          .triggerManualJob(repositoryId: 'repo-1');
      expect(again.status, SyncJobStatus.done);
      expect(await rowStatus(), 'done');
      expect(repo.requests, hasLength(2));
    });
  });

  test('runAndWait throws BackupCancelledException when cancelled', () async {
    final cancelWhen = Completer<void>();
    final run = controller().runAndWait(
      request,
      repository: _repo,
      cancelWhen: cancelWhen.future,
    );
    await _until(() => repo.requests.length == 1);
    cancelWhen.complete();
    await expectLater(run, throwsA(isA<BackupCancelledException>()));
  });

  test(
    'a user pause resets the crash-loop counter across three launches',
    () async {
      final store = container.read(pendingBackupStoreProvider);
      await store.put(
        PendingBackup(
          id: 'first',
          repositoryId: 'repo-1',
          request: request.copyWith(backupId: ''),
        ),
      );
      for (var launch = 1; launch <= 3; launch++) {
        repo.gate = Completer<Map<String, dynamic>>();
        await controller().resumeInterrupted();
        await _until(() => repo.requests.length == launch);
        final pending = await store.load();
        expect(pending, hasLength(1), reason: 'launch $launch dropped it');
        final id = pending.single.id;
        controller().pause(id);
        await _until(() => job(id).isPaused);
        for (var i = 0; i < 200; i++) {
          final left = await store.load();
          if (left.isNotEmpty && left.single.launches == 0) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect((await store.load()).single.launches, 0);
      }
      expect(repo.requests, hasLength(3));
    },
  );

  test(
    'a finished backup leaves the resume list after one retried remove',
    () async {
      final finish = Completer<Map<String, dynamic>>();
      repo.onBackup = (_) => finish.future;
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => repo.requests.length == 1);
      pendingStore.failRemoves = 1;

      finish.complete({'success': true});
      await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
      for (var i = 0; i < 200 && (await pending()).isNotEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      expect(await pending(), isEmpty);
      expect(pendingStore.failRemoves, 0);
    },
  );

  test('a remove that fails twice is tried once more, then given up without '
      'failing the backup', () async {
    final finish = Completer<Map<String, dynamic>>();
    repo.onBackup = (_) => finish.future;
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => repo.requests.length == 1);
    pendingStore.failRemoves = 2;

    finish.complete({'success': true});
    await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
    for (var i = 0; i < 200 && pendingStore.failRemoves > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect(pendingStore.failRemoves, 0, reason: 'exactly one retry');
    expect(job(id).status, BackupQueueJobStatus.succeeded);
  });

  test('backups interrupted by a quit resume with the stored password; '
      'one already resumed twice is dropped', () async {
    final store = container.read(pendingBackupStoreProvider);
    final stripped = request.copyWith(backupId: '');
    await store.put(
      PendingBackup(id: 'a', repositoryId: 'repo-1', request: stripped),
    );
    await store.put(
      PendingBackup(
        id: 'b',
        repositoryId: 'repo-1',
        request: stripped,
        launches: 2,
      ),
    );

    await controller().resumeInterrupted();
    await _until(() => repo.requests.length == 1);
    expect(repo.requests.single.backupId, 'repo-1');
    expect(repo.requests.single.sources, request.sources);
    final left = await pending();
    expect(left.single.launches, 1);
  });

  test(
    'iOS iCloud Pause stops the download, stays paused, and Resume carries on',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      folderPermissions.downloadGate = Completer();
      folderPermissions.downloadStarted = Completer();
      final id = await controller().enqueue(request, repository: _repo);
      await _until(() => folderPermissions.downloadStarted!.isCompleted);

      controller().pause(id);
      await _until(() => job(id).isPaused);
      expect(folderPermissions.cancelCalled, isTrue);
      expect(job(id).status, BackupQueueJobStatus.cancelled);
      expect(job(id).isTerminal, isFalse);
      expect(job(id).error, isNull);
      expect(repo.requests, isEmpty);
      expect((await pending()).single.id, id);
      expect(folderPermissions.beginCalls, ['/Users/me/Documents']);
      await _until(
        () => folderPermissions.endCalls.contains('/Users/me/Documents'),
      );

      // The next run (Resume) backs up the files that are ready now.
      folderPermissions.downloadGate = null;
      repo.onBackup = (_) async => {
        'snapshot_id': '',
        'snapshot_skipped': true,
        'tree_by_path': {},
      };
      controller().resume(id);
      await _until(() => job(id).status == BackupQueueJobStatus.succeeded);
      expect(repo.requests, hasLength(1));
      expect(repo.requests.single.preSkipped, isEmpty);
      await _until(() => folderPermissions.endCalls.length == 2);
    },
  );

  test('iOS holds every folder of a backup, and lets go of each', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const sources = ['/Users/me/Documents', '/Users/me/Photos'];
    repo.onBackup = (_) async => {
      'snapshot_id': '',
      'snapshot_skipped': true,
      'tree_by_path': {},
    };
    final finished = await controller().runAndWait(
      request.copyWith(sources: sources),
      repository: _repo,
    );
    expect(finished.status, BackupQueueJobStatus.succeeded);
    expect(folderPermissions.beginCalls, sources);
    expect(folderPermissions.endCalls, sources);
  });

  test('iOS iCloud download failures are sent as pre_skipped paths', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    folderPermissions.results.add(
      const IcloudDownloadResult(
        total: 2,
        downloaded: 1,
        failedPaths: ['/Users/me/Documents/iCloud-only.pages'],
        cancelled: false,
      ),
    );
    BackupRequest? sent;
    repo.onBackup = (request) async {
      sent = request;
      return {
        'snapshot_id': '',
        'snapshot_skipped': true,
        'skipped_count': 1,
        'skipped': [
          {'path': '/Users/me/Documents/iCloud-only.pages', 'reason': 'other'},
        ],
        'tree_by_path': {},
      };
    };
    final finished = await controller().runAndWait(request, repository: _repo);
    expect(finished.status, BackupQueueJobStatus.succeeded);
    expect(sent!.preSkipped.map((issue) => issue.path), [
      '/Users/me/Documents/iCloud-only.pages',
    ]);
    expect(finished.skippedCount, 1);
    expect(folderPermissions.beginCalls, ['/Users/me/Documents']);
    expect(folderPermissions.endCalls, ['/Users/me/Documents']);
  });

  test('iOS iCloud channel failure stops the backup as unreadable', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    folderPermissions.downloadError = const IcloudDownloadException('busy');
    final id = await controller().enqueue(request, repository: _repo);
    await _until(() => job(id).status == BackupQueueJobStatus.failed);
    final failed = job(id);
    expect(failed.error, isA<FfiException>());
    expect((failed.error! as FfiException).code, 'SOURCE_UNREADABLE');
    expect(failed.errorMessage, folderUnreadableCopy().fullText);
    expect(failed.attempt, 1);
    expect(repo.requests, isEmpty);
    expect(folderPermissions.beginCalls, ['/Users/me/Documents']);
    await _until(
      () => folderPermissions.endCalls.contains('/Users/me/Documents'),
    );
  });

  test(
    'a finished backup asks notifications through the permission service',
    () async {
      repo.onBackup = (_) async => {
        'snapshot_id': '',
        'snapshot_skipped': true,
        'tree_by_path': {},
      };
      await controller().runAndWait(request, repository: _repo);
      await _until(() => notificationPermissions.requests == 1);
      expect(
        notificationPermissions.state,
        NotificationPermissionState.refused,
      );
    },
  );

  test('the queue attaches the backup saved exclude rules', () async {
    const rules = ExcludeRules(
      entries: [ExcludeEntry.pattern('*.tmp')],
      followGitignore: true,
    );
    final repository = _repo.copyWith(excludeRules: rules);
    final id = await controller().enqueue(request, repository: repository);
    final queued = job(id);
    expect(queued.request.excludeRules, rules);
    controller().cancel(id);
  });
}
