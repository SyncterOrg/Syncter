import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/features/activity/application/pending_transfer_store.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/restore/application/restore_controller.dart';

const _repo = RepositoryConfig(id: 'repo-1', name: 'Home', path: '/r');

class _FakeRepo implements FFIRepository {
  final calls = <String>[];
  int cancelCalls = 0;
  Completer<Map<String, dynamic>>? gate;
  bool succeedNext = false;
  bool succeedAll = false;
  Object? failNext;
  final resumeFiles = <String>[];
  Map<String, dynamic> downloadResult = const {
    'local_path': '',
    'archive_name': 'version.zip',
  };
  void Function()? onCancel;

  /// Backups of other devices, as the key store lists them.
  List<Map<String, dynamic>> otherBackups = const [];

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => otherBackups;

  @override
  Future<OpenedBackup> openBackup(String backupId) async {
    calls.add('open:$backupId');
    return const OpenedBackup(
      remote: 'conn_theirs',
      path: '/r',
      thisDevice: false,
    );
  }

  Future<Map<String, dynamic>> _journalAndRun(
    String call,
    TransferRequest journal,
  ) {
    calls.add(call);
    final entry = TransferJournal.begin(
      kind: journal.kind,
      remote: journal.remote,
      path: journal.path,
      snapshotId: journal.snapshotId,
      destPath: journal.destPath,
      paths: journal.paths,
      directoryHandleToken: journal.directoryHandleToken,
      outputPath: journal.outputPath,
      overwrite: journal.overwrite,
    );
    final fail = failNext;
    if (fail != null) {
      failNext = null;
      TransferJournal.remove(entry.id);
      return Future<Map<String, dynamic>>.error(fail);
    }
    if (succeedNext || succeedAll) {
      succeedNext = false;
      TransferJournal.remove(entry.id);
      return Future.value(const {'success': true});
    }
    gate = Completer<Map<String, dynamic>>();
    return gate!.future.then(
      (value) {
        TransferJournal.remove(entry.id);
        return value;
      },
      onError: (Object error, StackTrace stackTrace) {
        if (error is! FfiException || !error.isCancelled) {
          TransferJournal.remove(entry.id);
        }
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
  }

  @override
  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String backupId, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
  }) {
    resumeFiles.add(resumeFile);
    return _journalAndRun(
      'restore:$snapshotID:$dest:$backupId:$overwrite:${includePaths.join(",")}',
      TransferRequest(
        id: 'journal-restore',
        kind: TransferKinds.restore,
        snapshotId: snapshotID,
        destPath: dest,
        paths: includePaths,
        overwrite: overwrite,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) => _journalAndRun(
    'extract:$snapshotId:${paths.join(",")}:$backupId:${destPath ?? ""}',
    TransferRequest(
      id: 'journal-extract',
      kind: TransferKinds.extractSelection,
      snapshotId: snapshotId,
      paths: paths,
      destPath: destPath ?? '',
    ),
  );

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) {
    calls.add('download:$snapshotId:$backupId');
    final result = downloadResult;
    downloadResult = const {'local_path': '', 'archive_name': 'version.zip'};
    return Future.value(result);
  }

  @override
  Future<bool> cancelOperation(String kind) async {
    cancelCalls++;
    calls.add('cancel:$kind');
    final current = gate;
    if (current != null && !current.isCompleted) {
      onCancel?.call();
      current.completeError(const FfiException('cancelled', code: 'CANCELLED'));
      return true;
    }
    return false;
  }

  @override
  Future<void> disconnect() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BlockingTransferStore extends PendingTransferStore {
  _BlockingTransferStore(super.database, {required super.supportDirectory});

  Completer<void>? putGate;
  bool putStarted = false;

  @override
  Future<void> put(TransferRequest request) async {
    putStarted = true;
    final gate = putGate;
    if (gate != null) await gate.future;
    await super.put(request);
  }
}

class _FakeConfigs implements RepositoryConfigService {
  List<RepositoryConfig> repos = const [_repo];

  @override
  Future<List<RepositoryConfig>> getRepositories() async {
    return repos;
  }

  @override
  Future<RepositoryConfig?> getSelectedRepository() async {
    final all = await getRepositories();
    return all.isEmpty ? null : all.first;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LockedConfigs implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async =>
      throw StateError('vault locked');

  @override
  Future<RepositoryConfig?> getSelectedRepository() async =>
      throw StateError('vault locked');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  _FakeFacade(this.repo);

  final FFIRepository repo;

  /// When set, connecting waits for it.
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

class _FakeFolderPermissions extends FolderPermissionService {
  // ignore: use_super_parameters
  _FakeFolderPermissions(AppDatabase database)
    : super(database, platform: TargetPlatform.iOS);

  final beginCalls = <String>[];
  final endCalls = <String>[];

  @override
  Future<Map<String, FolderAccessStatus>> statusAll() async => const {};

  @override
  Future<bool> beginAccess(String path) async {
    beginCalls.add(path);
    return true;
  }

  @override
  Future<void> endAccess(String path) async {
    endCalls.add(path);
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
  late _BlockingTransferStore store;
  late ProviderContainer container;
  late _FakeFacade facade;
  late _FakeFolderPermissions folderPermissions;
  late Directory support;

  setUp(() {
    support = Directory.systemTemp.createTempSync('syncter-pause');
    database = AppDatabase.test(NativeDatabase.memory());
    repo = _FakeRepo();
    facade = _FakeFacade(repo);
    folderPermissions = _FakeFolderPermissions(database);
    store = _BlockingTransferStore(
      database,
      supportDirectory: () async => support,
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        pendingTransferStoreProvider.overrideWithValue(store),
        folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        repositoryConfigServiceProvider.overrideWithValue(_FakeConfigs()),
        selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
        ffiRepositoryProvider.overrideWithValue(repo),
      ],
    );
  });

  tearDown(() async {
    TransferJournal.clear();
    container.dispose();
    await database.close();
    support.deleteSync(recursive: true);
  });

  test(
    'a paused restore persists without the password and resumes on tap',
    () async {
      final controller = container.read(restoreControllerProvider.notifier);
      final run = controller.performRestore(
        'snap-1',
        '/dest',
        overwrite: 'if-newer',
        includePaths: const ['/a'],
      );
      await _until(() => repo.calls.isNotEmpty);
      expect(repo.calls.single, 'restore:snap-1:/dest:repo-1:if-newer:/a');

      await controller.pause();
      await expectLater(run, throwsA(isA<FfiException>()));
      await _until(() => container.read(restorePausedProvider) != null);

      final store = container.read(pendingTransferStoreProvider);
      final saved = (await store.load()).single;
      expect(saved.kind, TransferKinds.restore);
      expect(saved.snapshotId, 'snap-1');
      expect(saved.destPath, '/dest');
      expect(saved.paths, ['/a']);
      expect(saved.overwrite, 'if-newer');
      expect(saved.toJson().keys, isNot(contains('password')));
      expect(saved.toJson().keys, isNot(contains('directory_handle_token')));
      expect(saved.toJson().values, isNot(contains('pw')));

      // The JSON written to app_preferences itself carries no secret.
      final row = await (database.select(
        database.appPreferences,
      )..where((t) => t.key.equals('pending_transfers_v1'))).getSingle();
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
          expect(value, isNot(contains('pw')));
        }
      }

      check(decoded, r'pending_transfers_v1');
      expect(row.value, isNot(contains('directory_handle_token')));

      // The engine keeps its plan next to the paused record. Both runs use the
      // same file, and it goes away with the record.
      final plan = File(repo.resumeFiles.single)..createSync(recursive: true);
      expect(plan.path, startsWith(support.path));

      repo.succeedNext = true;
      await controller.resume();
      expect(repo.calls.last, 'restore:snap-1:/dest:repo-1:if-newer:/a');
      expect(repo.resumeFiles.last, plan.path);
      await _until(() => !plan.existsSync());
      expect(container.read(restorePausedProvider), isNull);
      expect(await store.load(), isEmpty);
    },
  );

  test("a paused restore of another device's backup resumes on it", () async {
    // Its folder has the same name as this app's own backup, on other storage.
    const theirs = RepositoryConfig(
      id: 'theirs',
      name: 'Phone',
      path: '/r',
      type: 's3',
      remoteName: 'conn_theirs',
    );
    repo.otherBackups = const [
      {'id': 'theirs', 'name': 'Phone', 'storageType': 's3'},
    ];
    final controller = container.read(restoreControllerProvider.notifier);
    final run = controller.performRestore(
      'snap-1',
      '/dest',
      repository: theirs,
    );
    await _until(() => repo.calls.isNotEmpty);
    expect(repo.calls.single, contains(':theirs:'));
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await controller.pause();
    await caught;
    await _until(() => container.read(restorePausedProvider) != null);

    repo.succeedNext = true;
    await controller.resume();
    expect(repo.calls, contains('open:theirs'));
    expect(repo.calls.last, contains(':theirs:'));
  });

  test('cancel drops a paused restore and never resumes it', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    final run = controller.performRestore('snap-1', '/dest');
    await _until(() => repo.calls.isNotEmpty);
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await controller.pause();
    await caught;
    await _until(() => container.read(restorePausedProvider) != null);

    await controller.cancel();
    expect(container.read(restorePausedProvider), isNull);
    expect(await container.read(pendingTransferStoreProvider).load(), isEmpty);
    await controller.resume();
    expect(repo.calls.where((c) => c.startsWith('restore:')), hasLength(1));
  });

  test(
    'cancelling a restore that is still connecting never starts it',
    () async {
      facade.connectGate = Completer<void>();
      final controller = container.read(restoreControllerProvider.notifier);
      final run = controller.performRestore('snap-1', '/dest');
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      await _until(() => facade.connecting);
      await controller.cancel();
      facade.connectGate!.complete();
      await caught;
      expect(repo.calls.where((c) => c.startsWith('restore:')), isEmpty);
      expect(container.read(restorePausedProvider), isNull);
      expect(await store.load(), isEmpty);
    },
  );

  test(
    'cancelling a resumed download that is still connecting never starts it',
    () async {
      await store.put(
        const TransferRequest(
          id: 'paused-download',
          kind: TransferKinds.extractSelection,
          repositoryId: 'repo-1',
          snapshotId: 'snap-2',
          paths: ['/a.txt'],
        ),
      );
      facade.connectGate = Completer<void>();
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );
      final run = extract.resume();
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      await _until(() => facade.connecting);
      await extract.cancel();
      facade.connectGate!.complete();
      await caught;
      expect(repo.calls.where((c) => c.startsWith('extract:')), isEmpty);
      expect(container.read(extractPausedProvider), isNull);
      expect(await store.load(), isEmpty);
    },
  );

  test('a paused restore resumes on app start with the vault key', () async {
    final store = container.read(pendingTransferStoreProvider);
    await store.put(
      const TransferRequest(
        id: 'paused-restore',
        kind: TransferKinds.restore,
        repositoryId: 'repo-1',
        snapshotId: 'snap-1',
        destPath: '/dest',
        paths: ['/a', '/b'],
        overwrite: 'if-changed',
      ),
    );
    repo.succeedNext = true;
    await container.read(restoreControllerProvider.notifier).resumePending();
    expect(repo.calls.single, 'restore:snap-1:/dest:repo-1:if-changed:/a,/b');
    expect(await store.load(), isEmpty);
  });

  test('resume returns the result of the resumed browser download', () async {
    final store = container.read(pendingTransferStoreProvider);
    await store.put(
      const TransferRequest(
        id: 'paused-archive',
        kind: TransferKinds.downloadArchive,
        repositoryId: 'repo-1',
        snapshotId: 'snap-3',
      ),
    );
    container
        .read(restorePausedProvider.notifier)
        .set(
          const TransferRequest(
            id: 'paused-archive',
            kind: TransferKinds.downloadArchive,
            repositoryId: 'repo-1',
            snapshotId: 'snap-3',
          ),
        );
    repo.downloadResult = const {
      'local_path': '/tmp/Photos 2026-12-14 0941.zip',
      'archive_name': 'Photos 2026-12-14 0941.zip',
    };

    final result = await container
        .read(restoreControllerProvider.notifier)
        .resume();

    expect(
      result,
      containsPair('local_path', '/tmp/Photos 2026-12-14 0941.zip'),
    );
    expect(result, containsPair('archive_name', 'Photos 2026-12-14 0941.zip'));
    expect(repo.calls, contains('download:snap-3:repo-1'));
    expect(container.read(restorePausedProvider), isNull);
    expect(await store.load(), isEmpty);
  });

  test(
    'a paused download resumes from its stored snapshot and paths',
    () async {
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );
      TransferJournal.begin(
        kind: TransferKinds.extractSelection,
        remote: '',
        path: '/r',
        snapshotId: 'snap-2',
        paths: const ['/a.txt', '/b.txt'],
        destPath: '/out',
      );
      await extract.pause();
      final paused = container.read(extractPausedProvider);
      expect(paused, isNotNull);
      expect(paused!.paths, ['/a.txt', '/b.txt']);
      expect(paused.toJson().keys, isNot(contains('password')));
      expect(
        await container.read(pendingTransferStoreProvider).load(),
        hasLength(1),
      );

      repo.succeedNext = true;
      await extract.resume();
      expect(repo.calls.last, 'extract:snap-2:/a.txt,/b.txt:repo-1:/out');
      expect(container.read(extractPausedProvider), isNull);
      expect(
        await container.read(pendingTransferStoreProvider).load(),
        isEmpty,
      );
    },
  );

  test('a paused restore keeps the access to its browser folder', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    container
        .read(restorePausedProvider.notifier)
        .set(
          const TransferRequest(
            id: 'browser-restore',
            kind: TransferKinds.restoreToDirectory,
            snapshotId: 'snap-1',
            directoryHandleToken: 'handle-1',
          ),
        );
    expect(controller.needsFolder('handle-1'), isTrue);
    expect(controller.needsFolder('handle-2'), isFalse);

    await controller.cancel();
    expect(controller.needsFolder('handle-1'), isFalse);
  });

  test('a browser-folder restore is never written to disk', () async {
    final store = container.read(pendingTransferStoreProvider);
    const browserRequest = TransferRequest(
      id: 'browser-restore',
      kind: TransferKinds.restoreToDirectory,
      snapshotId: 'snap-1',
      directoryHandleToken: 'live-handle-secret',
      destPath: 'Backups',
    );
    expect(
      browserRequest.toJson().keys,
      isNot(contains('directory_handle_token')),
    );
    expect(
      browserRequest.toJson().values,
      isNot(contains('live-handle-secret')),
    );
    await store.put(browserRequest);
    final rows = await database.select(database.appPreferences).get();
    expect(rows.where((r) => r.key == 'pending_transfers_v1'), isEmpty);
    expect(await store.load(), isEmpty);

    // A stored record that needs the browser's folder is ignored on load.
    await database
        .into(database.appPreferences)
        .insert(
          AppPreferencesCompanion.insert(
            key: 'pending_transfers_v1',
            value: jsonEncode([browserRequest.toJson()]),
          ),
        );
    expect(await store.load(), isEmpty);
  });

  test(
    'pausing a resumed download replaces its one canonical record',
    () async {
      final paused = const TransferRequest(
        id: 'paused-download',
        kind: TransferKinds.extractSelection,
        repositoryId: 'repo-1',
        snapshotId: 'snap-2',
        paths: ['/a.txt', '/b.txt'],
        destPath: '/out',
      );
      await store.put(paused);
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );
      final run = extract.resume();
      await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      await extract.pause();
      await caught;
      await _until(() => container.read(extractPausedProvider) != null);
      final saved = await store.load();
      expect(saved, hasLength(1));
      expect(saved.single.id, paused.id);
      expect(container.read(extractPausedProvider)!.id, paused.id);
      expect(TransferJournal.active, isEmpty);
    },
  );

  test('cancelling a resumed download removes its stored record', () async {
    final paused = const TransferRequest(
      id: 'paused-download',
      kind: TransferKinds.extractSelection,
      repositoryId: 'repo-1',
      snapshotId: 'snap-2',
      paths: ['/a.txt', '/b.txt'],
      destPath: '/out',
    );
    await store.put(paused);
    final extract = container.read(extractProgressControllerProvider.notifier);
    final run = extract.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await extract.cancel();
    await caught;
    expect(await store.load(), isEmpty);
    expect(container.read(extractPausedProvider), isNull);
    expect(TransferJournal.active, isEmpty);
  });

  test('pausing a resumed restore keeps one canonical record and leaves no '
      'journal entry', () async {
    const paused = TransferRequest(
      id: 'paused-restore',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-1',
      destPath: '/dest',
      paths: ['/a'],
      overwrite: 'if-changed',
    );
    await store.put(paused);
    final controller = container.read(restoreControllerProvider.notifier);
    final run = controller.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await controller.pause();
    await caught;
    await _until(() => container.read(restorePausedProvider) != null);
    final saved = await store.load();
    expect(saved, hasLength(1));
    expect(saved.single.id, paused.id);
    expect(container.read(restorePausedProvider)!.id, paused.id);
    expect(TransferJournal.active, isEmpty);
  });

  test('cancelling a resumed restore removes its stored record', () async {
    const paused = TransferRequest(
      id: 'paused-restore',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-1',
      destPath: '/dest',
      paths: ['/a'],
      overwrite: 'if-changed',
    );
    await store.put(paused);
    final controller = container.read(restoreControllerProvider.notifier);
    final run = controller.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await controller.cancel();
    await caught;
    expect(await store.load(), isEmpty);
    expect(container.read(restorePausedProvider), isNull);
    expect(TransferJournal.active, isEmpty);
  });

  test(
    'cancel during a restore pause that is still saving drops the job',
    () async {
      final controller = container.read(restoreControllerProvider.notifier);
      final run = controller.performRestore('snap-1', '/dest');
      await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      store.putGate = Completer<void>();
      store.putStarted = false;
      final pause = controller.pause();
      await _until(() => store.putStarted);
      final cancel = controller.cancel();
      store.putGate!.complete();
      await pause;
      await cancel;
      await caught;
      await _until(() => container.read(restorePausedProvider) == null);
      expect(container.read(restorePausedProvider), isNull);
      expect(await store.load(), isEmpty);
      expect(TransferJournal.active, isEmpty);
    },
  );

  test(
    'a restore pause just before completion leaves no ghost paused job',
    () async {
      final controller = container.read(restoreControllerProvider.notifier);
      final run = controller.performRestore('snap-1', '/dest');
      await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
      repo.gate!.complete(const {'success': true});
      await controller.pause();
      await run;
      expect(container.read(restorePausedProvider), isNull);
      expect(await store.load(), isEmpty);
      expect(TransferJournal.active, isEmpty);
    },
  );

  test('two quick restore resume taps run the restore once', () async {
    const paused = TransferRequest(
      id: 'paused-restore',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-1',
      destPath: '/dest',
      overwrite: 'if-changed',
    );
    await store.put(paused);
    final controller = container.read(restoreControllerProvider.notifier);
    final first = controller.resume();
    final second = controller.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(repo.calls.where((c) => c.startsWith('restore:')), hasLength(1));
    repo.gate!.complete(const {'success': true});
    await Future.wait([first, second]);
    expect(await store.load(), isEmpty);
  });

  test('two quick download resume taps run the download once', () async {
    const paused = TransferRequest(
      id: 'paused-download',
      kind: TransferKinds.extractSelection,
      repositoryId: 'repo-1',
      snapshotId: 'snap-2',
      paths: ['/a.txt'],
    );
    await store.put(paused);
    final extract = container.read(extractProgressControllerProvider.notifier);
    final first = extract.resume();
    final second = extract.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(repo.calls.where((c) => c.startsWith('extract:')), hasLength(1));
    repo.gate!.complete(const {'success': true});
    await Future.wait([first, second]);
    expect(await store.load(), isEmpty);
    expect(container.read(extractPausedProvider), isNull);
  });

  test('cancel during a download pause that is still saving drops the job '
      'and its journal entry', () async {
    TransferJournal.begin(
      kind: TransferKinds.extractSelection,
      remote: '',
      path: '/r',
      snapshotId: 'snap-2',
      paths: const ['/a.txt'],
    );
    final extract = container.read(extractProgressControllerProvider.notifier);
    store.putGate = Completer<void>();
    store.putStarted = false;
    final pause = extract.pause();
    await _until(() => store.putStarted);
    final cancel = extract.cancel();
    store.putGate!.complete();
    await pause;
    await cancel;
    await _until(() => container.read(extractPausedProvider) == null);
    expect(container.read(extractPausedProvider), isNull);
    expect(await store.load(), isEmpty);
    expect(TransferJournal.active, isEmpty);
  });

  test(
    'a download pause just before completion leaves no ghost paused job',
    () async {
      final paused = const TransferRequest(
        id: 'paused-download',
        kind: TransferKinds.extractSelection,
        repositoryId: 'repo-1',
        snapshotId: 'snap-2',
        paths: ['/a.txt'],
      );
      await store.put(paused);
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );
      final run = extract.resume();
      await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
      repo.gate!.complete(const {'success': true});
      await extract.pause();
      await run;
      expect(container.read(extractPausedProvider), isNull);
      expect(await store.load(), isEmpty);
      expect(TransferJournal.active, isEmpty);
    },
  );

  test(
    'two quick pause taps on a resumed download keep one canonical record',
    () async {
      final paused = const TransferRequest(
        id: 'paused-download',
        kind: TransferKinds.extractSelection,
        repositoryId: 'repo-1',
        snapshotId: 'snap-2',
        paths: ['/a.txt'],
      );
      await store.put(paused);
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );
      final run = extract.resume();
      await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      final first = extract.pause();
      final second = extract.pause();
      await Future.wait([first, second]);
      await caught;
      await _until(() => container.read(extractPausedProvider) != null);
      final saved = await store.load();
      expect(saved, hasLength(1));
      expect(saved.single.id, paused.id);
      expect(TransferJournal.active, isEmpty);
    },
  );

  test(
    'cancel deletes the plan even when the engine writes it after cancel',
    () async {
      final controller = container.read(restoreControllerProvider.notifier);
      final run = controller.performRestore(
        'snap-1',
        '/dest',
        overwrite: 'never',
      );
      await _until(() => repo.calls.isNotEmpty);
      final caught = expectLater(run, throwsA(isA<FfiException>()));
      final plan = File(repo.resumeFiles.single);
      // The engine stamps and saves its plan on the way out of a stop.
      repo.onCancel = () => plan.createSync(recursive: true);
      await controller.cancel();
      await caught;
      expect(plan.existsSync(), isFalse);
      expect(container.read(restorePausedProvider), isNull);
      expect(await store.load(), isEmpty);
    },
  );

  test('a paused restore keeps its engine plan for the resumed run', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    final run = controller.performRestore(
      'snap-1',
      '/dest',
      overwrite: 'if-newer',
    );
    await _until(() => repo.calls.isNotEmpty);
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    final plan = File(repo.resumeFiles.single);
    repo.onCancel = () => plan.createSync(recursive: true);
    await controller.pause();
    await caught;
    await _until(() => container.read(restorePausedProvider) != null);
    expect(plan.existsSync(), isTrue);
    expect((await store.load()).single.overwrite, 'if-newer');

    await controller.cancel();
    expect(plan.existsSync(), isFalse);
    expect(await store.load(), isEmpty);
  });

  test(
    'a paused restore survives a repository lookup failure on start',
    () async {
      final locked = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          pendingTransferStoreProvider.overrideWithValue(store),
          repositoryConfigServiceProvider.overrideWithValue(_LockedConfigs()),
          selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
          ffiRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(locked.dispose);
      await store.put(
        const TransferRequest(
          id: 'paused-restore',
          kind: TransferKinds.restore,
          repositoryId: 'repo-1',
          snapshotId: 'snap-1',
          destPath: '/dest',
          overwrite: 'never',
        ),
      );
      await locked.read(restoreControllerProvider.notifier).resumePending();
      expect(await store.load(), hasLength(1));
      expect(repo.calls, isEmpty);
    },
  );

  test('two paused restores both resume from the Resume action', () async {
    const older = TransferRequest(
      id: 'paused-a',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-a',
      destPath: '/a',
      overwrite: 'never',
      createdAtMillis: 1,
    );
    const newer = TransferRequest(
      id: 'paused-b',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-b',
      destPath: '/b',
      overwrite: 'if-newer',
      createdAtMillis: 2,
    );
    await store.put(older);
    await store.put(newer);
    container.read(restorePausedProvider.notifier).set(newer);
    repo.succeedAll = true;
    await container.read(restoreControllerProvider.notifier).resume();
    final restored = repo.calls
        .where((call) => call.startsWith('restore:'))
        .toList();
    expect(restored, hasLength(2));
    expect(restored[0], contains('snap-a'));
    expect(restored[1], contains('snap-b'));
    expect(await store.load(), isEmpty);
    expect(container.read(restorePausedProvider), isNull);
  });

  test('Pause during a resume leaves the restores after it waiting', () async {
    for (final (index, name) in ['a', 'b'].indexed) {
      await store.put(
        TransferRequest(
          id: 'paused-$name',
          kind: TransferKinds.restore,
          repositoryId: 'repo-1',
          snapshotId: 'snap-$name',
          destPath: '/$name',
          createdAtMillis: index + 1,
        ),
      );
    }
    final controller = container.read(restoreControllerProvider.notifier);
    final resuming = controller.resumePending();
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    await controller.pause();
    // The next one would wait for its own end.
    await resuming.timeout(const Duration(seconds: 2));
    expect(repo.calls.where((c) => c.startsWith('restore:')), hasLength(1));
    expect((await store.load()).map((e) => e.id), {'paused-a', 'paused-b'});
  });

  test('one unreadable entry does not drop the other paused jobs', () async {
    await store.put(
      const TransferRequest(
        id: 'paused-a',
        kind: TransferKinds.restore,
        snapshotId: 'snap-a',
        destPath: '/a',
      ),
    );
    final row = await database.select(database.appPreferences).getSingle();
    final saved = [null, ...jsonDecode(row.value) as List];
    await database
        .update(database.appPreferences)
        .write(AppPreferencesCompanion(value: Value(jsonEncode(saved))));
    expect((await store.load()).single.id, 'paused-a');
  });

  test('cancelling a paused download drops it', () async {
    final extract = container.read(extractProgressControllerProvider.notifier);
    TransferJournal.begin(
      kind: TransferKinds.extractSelection,
      remote: '',
      path: '/r',
      snapshotId: 'snap-2',
      paths: const ['/a.txt'],
    );
    await extract.pause();
    await extract.cancel();
    expect(container.read(extractPausedProvider), isNull);
    expect(await container.read(pendingTransferStoreProvider).load(), isEmpty);
  });

  test('cancelling one of two paused downloads shows the other, and Resume '
      'still works', () async {
    TransferRequest paused(String id) => TransferRequest(
      id: id,
      kind: TransferKinds.extractSelection,
      repositoryId: 'repo-1',
      snapshotId: id,
      paths: const ['/a.txt'],
    );
    await store.put(paused('older'));
    await store.put(paused('newer'));
    container.read(extractPausedProvider.notifier).set(paused('newer'));
    final extract = container.read(extractProgressControllerProvider.notifier);

    await extract.cancel();
    expect(container.read(extractPausedProvider)?.id, 'older');

    repo.succeedAll = true;
    await extract.resume();
    expect(
      repo.calls.where((c) => c.startsWith('extract:older')),
      hasLength(1),
    );
    expect(repo.calls.where((c) => c.startsWith('extract:newer')), isEmpty);
    expect(await store.load(), isEmpty);
    expect(container.read(extractPausedProvider), isNull);
  });

  test(
    'a new download hides a paused one, so Cancel stops only the new one',
    () async {
      const older = TransferRequest(
        id: 'older',
        kind: TransferKinds.extractSelection,
        repositoryId: 'repo-1',
        snapshotId: 'snap-1',
        paths: ['/a.txt'],
      );
      await store.put(older);
      container.read(extractPausedProvider.notifier).set(older);
      final extract = container.read(
        extractProgressControllerProvider.notifier,
      );

      extract.startPolling();
      expect(container.read(extractPausedProvider), isNull);
      await extract.cancel();
      extract.stopPolling();
      await _until(() => container.read(extractPausedProvider)?.id == 'older');
      expect(await store.load(), hasLength(1));
    },
  );

  test('cancelling one of two paused restores shows the other, and Resume '
      'still works', () async {
    TransferRequest paused(String id) => TransferRequest(
      id: id,
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: id,
      destPath: '/out',
    );
    await store.put(paused('older'));
    await store.put(paused('newer'));
    container.read(restorePausedProvider.notifier).set(paused('newer'));
    final restore = container.read(restoreControllerProvider.notifier);

    await restore.cancel();
    expect(container.read(restorePausedProvider)?.id, 'older');

    repo.succeedAll = true;
    await restore.resume();
    expect(
      repo.calls.where((c) => c.startsWith('restore:older')),
      hasLength(1),
    );
    expect(repo.calls.where((c) => c.startsWith('restore:newer')), isEmpty);
    expect(await store.load(), isEmpty);
    expect(container.read(restorePausedProvider), isNull);
  });

  test('cancelling a paused restore never stops a running restore', () async {
    const paused = TransferRequest(
      id: 'paused-restore',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-paused',
      destPath: '/paused',
    );
    await store.put(paused);
    final restore = container.read(restoreControllerProvider.notifier);
    final run = restore.performRestore('snap-running', '/running');
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    container.read(restorePausedProvider.notifier).set(paused);
    expect(repo.cancelCalls, 0);

    await restore.cancel();
    expect(container.read(restorePausedProvider), isNull);
    expect((await store.load()).single.snapshotId, 'snap-running');
    expect(repo.cancelCalls, 0);
    expect(repo.gate!.isCompleted, isFalse);
    repo.gate!.complete(const {'success': true});
    await run;
    expect(repo.calls.where((c) => c.startsWith('restore:')), hasLength(1));
  });

  test('cancelling a paused download never stops a running download', () async {
    const paused = TransferRequest(
      id: 'paused-download',
      kind: TransferKinds.extractSelection,
      repositoryId: 'repo-1',
      snapshotId: 'snap-1',
      paths: ['/a.txt'],
    );
    const running = TransferRequest(
      id: 'running-download',
      kind: TransferKinds.extractSelection,
      repositoryId: 'repo-1',
      snapshotId: 'snap-2',
      paths: ['/b.txt'],
    );
    await store.put(running);
    final extract = container.read(extractProgressControllerProvider.notifier);
    final run = extract.resume();
    await _until(() => repo.calls.any((c) => c.startsWith('extract:')));
    container.read(extractPausedProvider.notifier).set(paused);
    expect(container.read(extractPausedProvider)?.id, 'paused-download');
    expect(repo.cancelCalls, 0);

    await extract.cancel();
    expect(container.read(extractPausedProvider), isNull);
    expect(repo.cancelCalls, 0);
    expect(repo.gate!.isCompleted, isFalse);
    repo.gate!.complete(const {'success': true});
    await run;
    expect(
      repo.calls.where((c) => c.startsWith('extract:snap-2')),
      hasLength(1),
    );
  });

  test(
    'a running restore hides a paused one, which shows again when it ends',
    () async {
      const paused = TransferRequest(
        id: 'paused-restore',
        kind: TransferKinds.restore,
        repositoryId: 'repo-1',
        snapshotId: 'snap-paused',
        destPath: '/paused',
      );
      await store.put(paused);
      container.read(restorePausedProvider.notifier).set(paused);
      final restore = container.read(restoreControllerProvider.notifier);
      repo.succeedAll = true;
      await restore.performRestore('snap-running', '/running');
      expect(container.read(restorePausedProvider)?.id, 'paused-restore');
      expect(await store.load(), hasLength(1));
    },
  );

  test(
    'a second transfer is refused and leaves the running one alone',
    () async {
      final controller = container.read(restoreControllerProvider.notifier);
      final first = controller.performRestore('snap-1', '/one');
      await pumpEventQueue();
      await expectLater(
        controller.performRestore('snap-2', '/two'),
        throwsA(same(transferBusy)),
      );
      expect(uiErrorMessage(transferBusy), contains('Wait a moment'));
      expect(container.read(restoreControllerProvider).isLoading, isTrue);
      repo.gate!.complete(const {'success': true});
      await first;
      expect(repo.calls.where((c) => c.startsWith('restore:')), [
        startsWith('restore:snap-1:/one:repo-1'),
      ]);
    },
  );

  group('a restore that ends with the app', () {
    /// The app starts again, while the engine of the last run is gone.
    RestoreController restart() {
      TransferJournal.clear();
      final next = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          pendingTransferStoreProvider.overrideWithValue(store),
          folderPermissionServiceProvider.overrideWithValue(folderPermissions),
          repositoryConfigServiceProvider.overrideWithValue(_FakeConfigs()),
          selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
          ffiRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(next.dispose);
      container = next;
      return next.read(restoreControllerProvider.notifier);
    }

    Iterable<String> restores() =>
        repo.calls.where((call) => call.startsWith('restore:'));

    /// Starts a restore of [overwrite] and leaves it running.
    Future<void> start({String overwrite = 'if-changed', bool delete = false}) {
      container
          .read(restoreControllerProvider.notifier)
          .performRestore(
            'snap-1',
            '/dest',
            overwrite: overwrite,
            delete: delete,
            confirmDelete: delete,
          )
          .ignore();
      return _until(() => restores().length == 1);
    }

    test('waits for a tap, without a secret on disk', () async {
      for (final (overwrite, delete) in [
        ('if-changed', false),
        ('never', false),
        ('always', true),
      ]) {
        repo.calls.clear();
        await start(overwrite: overwrite, delete: delete);
        final row = await (database.select(
          database.appPreferences,
        )..where((t) => t.key.equals('pending_transfers_v1'))).getSingle();
        expect(
          row.value,
          isNot(matches(RegExp('password|token|secret', caseSensitive: false))),
        );

        var controller = restart();
        await controller.resumePending();
        expect(restores(), hasLength(1), reason: '$overwrite, $delete');
        expect(container.read(restorePausedProvider), isNotNull);

        // An error after the tap gives it no leave to start by itself.
        repo.failNext = const FfiException('no network');
        await expectLater(controller.resume(), throwsA(isA<FfiException>()));
        controller = restart();
        await controller.resumePending();
        expect(restores(), hasLength(2), reason: '$overwrite, $delete');

        repo.succeedNext = true;
        await controller.resume();
        expect(restores(), hasLength(3));
        expect(restores().last, restores().first);
        expect(await store.load(), isEmpty);
      }
    });

    test('does not start with a tap on another one', () async {
      await start(overwrite: 'always', delete: true);
      final held = (await store.load()).single.id;
      await store.put(
        const TransferRequest(
          id: 'shown',
          kind: TransferKinds.restore,
          repositoryId: 'repo-1',
          snapshotId: 'shown',
          destPath: '/out',
        ),
      );
      final controller = restart();
      container
          .read(restorePausedProvider.notifier)
          .set((await store.load()).last);
      repo.succeedAll = true;
      await controller.resume();
      expect(restores(), hasLength(2));
      expect(restores().last, startsWith('restore:shown'));
      expect(container.read(restorePausedProvider)?.id, held);
    });

    test('is not kept for a dry run or on a computer', () async {
      container
          .read(restoreControllerProvider.notifier)
          .performRestore('snap-1', '/dest', dryRun: true)
          .ignore();
      await _until(() => restores().length == 1);
      expect(await store.load(), isEmpty);

      repo.calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      restart();
      await start();
      expect(await store.load(), isEmpty);
    });
  });

  test('retry starts the same restore again with the same options', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    repo.failNext = const FfiException('connection dropped');
    await expectLater(
      controller.performRestore(
        'snap-1',
        '/dest',
        overwrite: 'never',
        includePaths: const ['/a', '/b'],
      ),
      throwsA(isA<FfiException>()),
    );
    expect(controller.hasRetryableFailure, isTrue);
    repo.succeedNext = true;
    await controller.retryLast();
    expect(repo.calls.where((c) => c.startsWith('restore:')), [
      'restore:snap-1:/dest:repo-1:never:/a,/b',
      'restore:snap-1:/dest:repo-1:never:/a,/b',
    ]);
  });

  test(
    'retry fails gently when the backup is disconnected or vault locked',
    () async {
      final configs =
          container.read(repositoryConfigServiceProvider) as _FakeConfigs;
      final controller = container.read(restoreControllerProvider.notifier);
      repo.failNext = const FfiException('connection dropped');
      await expectLater(
        controller.performRestore('snap-1', '/dest'),
        throwsA(isA<FfiException>()),
      );
      final before = repo.calls.length;
      configs.repos = const [];
      await controller.retryLast(reportFailure: true);
      expect(repo.calls, hasLength(before));
      expect(controller.hasRetryableFailure, isTrue);

      configs.repos = const [_repo];
      repo.succeedNext = true;
      await controller.retryLast();
      expect(repo.calls.where((c) => c.startsWith('restore:')), hasLength(2));
    },
  );

  test(
    'paused restores survive a new container and cancel then resume works',
    () async {
      TransferRequest paused(String id) => TransferRequest(
        id: id,
        kind: TransferKinds.restore,
        repositoryId: 'repo-1',
        snapshotId: id,
        destPath: '/out',
      );
      await store.put(paused('older'));
      await store.put(paused('newer'));
      final restarted = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          pendingTransferStoreProvider.overrideWithValue(store),
          repositoryConfigServiceProvider.overrideWithValue(_FakeConfigs()),
          selectedRepositorySessionFacadeProvider.overrideWithValue(facade),
          ffiRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(restarted.dispose);
      final restore = restarted.read(restoreControllerProvider.notifier);
      restarted.read(restorePausedProvider.notifier).set(paused('newer'));
      await restore.cancel();
      expect(restarted.read(restorePausedProvider)?.id, 'older');

      repo.succeedAll = true;
      await restore.resume();
      final restored = repo.calls
          .where((call) => call.startsWith('restore:'))
          .toList();
      expect(restored, hasLength(1));
      expect(restored.single, contains('restore:older:/out:repo-1'));
      expect(await store.load(), isEmpty);
      expect(restarted.read(restorePausedProvider), isNull);
    },
  );

  test('a new restore runs and can pause after an active Cancel', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    final first = controller.performRestore('snap-1', '/dest');
    await _until(() => repo.calls.any((c) => c.startsWith('restore:')));
    final caught = expectLater(first, throwsA(isA<FfiException>()));
    await controller.cancel();
    await caught;
    expect(container.read(restorePausedProvider), isNull);
    expect(await store.load(), isEmpty);

    repo.succeedAll = true;
    await controller.performRestore('snap-2', '/dest2');
    expect(
      repo.calls.where((c) => c.startsWith('restore:snap-2')),
      hasLength(1),
    );
  });

  test('restore and resume hold and release destination access', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    repo.succeedAll = true;
    await controller.performRestore('snap-1', '/dest');
    expect(folderPermissions.beginCalls, ['/dest']);
    expect(folderPermissions.endCalls, ['/dest']);

    const paused = TransferRequest(
      id: 'paused-restore',
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: 'snap-resume',
      destPath: '/resumed',
    );
    await store.put(paused);
    container.read(restorePausedProvider.notifier).set(paused);
    await controller.resume();
    expect(folderPermissions.beginCalls, ['/dest', '/resumed']);
    expect(folderPermissions.endCalls, ['/dest', '/resumed']);
  });

  test('failed and cancelled restores release destination access', () async {
    final controller = container.read(restoreControllerProvider.notifier);
    repo.failNext = const FfiException('connection dropped');
    await expectLater(
      controller.performRestore('snap-1', '/dest'),
      throwsA(isA<FfiException>()),
    );
    expect(folderPermissions.beginCalls, ['/dest']);
    expect(folderPermissions.endCalls, ['/dest']);

    final run = controller.performRestore('snap-2', '/cancelled');
    await _until(() => repo.calls.any((c) => c.startsWith('restore:snap-2')));
    final caught = expectLater(run, throwsA(isA<FfiException>()));
    await controller.cancel();
    await caught;
    expect(folderPermissions.beginCalls, ['/dest', '/cancelled']);
    expect(folderPermissions.endCalls, ['/dest', '/cancelled']);
  });

  test('a failed restore shows the newest stored paused one again', () async {
    TransferRequest paused(String id) => TransferRequest(
      id: id,
      kind: TransferKinds.restore,
      repositoryId: 'repo-1',
      snapshotId: id,
      destPath: '/out',
      createdAtMillis: id == 'newer' ? 2 : 1,
    );
    await store.put(paused('older'));
    await store.put(paused('newer'));
    container.read(restorePausedProvider.notifier).set(paused('newer'));
    final restore = container.read(restoreControllerProvider.notifier);
    repo.failNext = const FfiException('connection dropped');
    await expectLater(
      restore.performRestore('snap-running', '/running'),
      throwsA(isA<FfiException>()),
    );
    expect(container.read(restorePausedProvider)?.id, 'newer');
    expect(await store.load(), hasLength(2));
  });
}
