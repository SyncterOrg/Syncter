import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/data/pending_backup_store.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

const _repo = RepositoryConfig(
  id: 'repo-1',
  name: 'Home',
  path: '/r',
  password: 'pw',
);

/// A repository whose backup runs [onBackup]; cancelBackup ends a backup
/// blocked on [gate] the way the engine does.
class _FakeRepo implements FFIRepository {
  Future<Map<String, dynamic>> Function(BackupRequest)? onBackup;
  final requests = <BackupRequest>[];
  Completer<Map<String, dynamic>> gate = Completer();

  @override
  Future<Map<String, dynamic>> backup(BackupRequest request) {
    requests.add(request);
    return onBackup?.call(request) ?? gate.future;
  }

  @override
  Future<bool> cancelBackup() async {
    if (gate.isCompleted) return false;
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

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: repository,
    ffiRepository: repo,
    effectiveRemote: 'local',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Every method of these returns `Future<void>`.
class _Quiet implements LocalNotificationService, ActivityLedgerService {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Repositories implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [_repo];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition never became true');
}

void main() {
  late AppDatabase database;
  late _FakeRepo repo;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    repo = _FakeRepo();
    final quiet = _Quiet();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _FakeFacade(repo),
        ),
        localNotificationServiceProvider.overrideWithValue(quiet),
        activityLedgerServiceProvider.overrideWithValue(quiet),
        repositoryConfigServiceProvider.overrideWithValue(_Repositories()),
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
    password: 'pw',
  );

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

  test('backups interrupted by a quit resume with the stored password; '
      'one already resumed twice is dropped', () async {
    final store = container.read(pendingBackupStoreProvider);
    final stripped = request.copyWith(password: '');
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
    expect(repo.requests.single.password, 'pw');
    expect(repo.requests.single.sources, request.sources);
    final left = await pending();
    expect(left.single.launches, 1);
  });
}
