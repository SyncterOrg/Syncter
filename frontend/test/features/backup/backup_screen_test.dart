import 'package:drift/native.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/platform_detection.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_screen.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/app_runtime_profile_provider.dart';
import 'package:syncter/src/features/permissions/application/folder_permissions_controller.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../support/fake_storage_access.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
);

const _remoteRepository = RepositoryConfig(
  id: 'repo-1',
  name: 'Photos',
  path: 'bucket/backups',
  type: 's3',
  remoteName: 'r2',
);

class _Picker extends FilePickerPlatform {
  final directories = <String?>[];
  int directoryCalls = 0;
  int pickFilesCalls = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    directoryCalls++;
    if (directories.isEmpty) return null;
    return directories.removeAt(0);
  }

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickFilesCalls++;
    return const [];
  }
}

class _Configs implements RepositoryConfigService {
  _Configs(this.repository, [this.others = const []]);

  final List<RepositoryConfig> others;

  final RepositoryConfig repository;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => [
    repository,
    ...others,
  ];

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => repository;

  @override
  Future<String?> getSelectedRepositoryId() async => repository.id;

  @override
  Future<void> setSelectedRepositoryId(String? id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Defaults implements BackupDefaultsService {
  @override
  Future<String> resolveCompressionForRepository(
    RepositoryConfig? repository,
  ) async => kBackupCompressionAuto;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Policy implements SyncPolicyService {
  _Policy([this.policies = const {}]);

  final Map<String, SyncPolicy> policies;

  @override
  Future<SyncPolicy> getPolicy(String repositoryId) async =>
      policies[repositoryId] ?? const SyncPolicy();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Facade implements SelectedRepositorySessionFacade {
  _Facade(this.repo);

  final FFIRepository repo;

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

class _QuietRepo implements FFIRepository {
  @override
  Future<List<String>> listSnapshots() async => const [];

  @override
  Future<void> disconnect() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Queue extends BackupQueueController {
  final requests = <BackupRequest>[];
  final repositories = <RepositoryConfig>[];
  final pauseCalls = <String>[];
  final resumeCalls = <String>[];
  final cancelCalls = <String>[];
  int _next = 1;

  @override
  BackupQueueState build() => const BackupQueueState();

  BackupQueueJob _job(
    String id,
    BackupRequest request,
    RepositoryConfig repository, {
    BackupQueueJobStatus status = BackupQueueJobStatus.queued,
    BackupProgress progress = const BackupProgress(),
    bool paused = false,
    String? snapshotId,
    Map<String, dynamic>? resultData,
    String? errorMessage,
    DateTime? finishedAt,
  }) {
    return BackupQueueJob(
      id: id,
      repository: repository,
      request: request,
      status: status,
      progress: progress,
      paused: paused,
      snapshotId: snapshotId,
      resultData: resultData,
      errorMessage: errorMessage,
      createdAt: DateTime.now(),
      finishedAt: finishedAt,
    );
  }

  @override
  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
  }) async {
    requests.add(request);
    repositories.add(repository);
    final id = 'job-${_next++}';
    state = state.copyWith(
      jobs: [...state.jobs, _job(id, request, repository)],
    );
    return id;
  }

  void update(String id, BackupQueueJob Function(BackupQueueJob job) change) {
    state = state.copyWith(
      jobs: [
        for (final job in state.jobs)
          if (job.id == id) change(job) else job,
      ],
    );
  }

  @override
  void pause(String jobId) {
    pauseCalls.add(jobId);
    update(
      jobId,
      (job) => _job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.cancelled,
        progress: job.progress,
        paused: true,
      ),
    );
  }

  @override
  void resume(String jobId) {
    resumeCalls.add(jobId);
    update(
      jobId,
      (job) => _job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.archiving,
        progress: job.progress,
      ),
    );
  }

  @override
  void cancel(String jobId) {
    cancelCalls.add(jobId);
    update(
      jobId,
      (job) => _job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.cancelled,
        progress: job.progress,
        finishedAt: DateTime.now(),
      ),
    );
  }

  @override
  void clearFinished() {
    state = state.copyWith(
      jobs: state.jobs.where((job) => !job.isTerminal).toList(),
    );
  }
}

class _FolderPermissions extends FolderPermissionService {
  // ignore: use_super_parameters
  _FolderPermissions(AppDatabase database)
    : super(database, platform: TargetPlatform.iOS);

  final picked = <String>[];
  final remembered = <String>[];

  @override
  Future<Map<String, FolderAccessStatus>> statusAll() async => const {};

  @override
  Future<FolderAccessStatus?> pickFolder() async {
    if (picked.isEmpty) return null;
    final path = picked.removeAt(0);
    return FolderAccessStatus(
      path: path,
      state: FolderAccessState.ok,
      resolvedPath: path,
      needsRepick: false,
    );
  }

  @override
  Future<void> remember(String path) async {
    remembered.add(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late _Picker picker;
  late FilePickerPlatform previousPicker;
  late _Queue queue;
  late _FolderPermissions folderPermissions;
  late FakeStorageAccess storage;
  late ProviderContainer container;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    picker = _Picker();
    previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    queue = _Queue();
    folderPermissions = _FolderPermissions(database);
    storage = FakeStorageAccess(allowed: true);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        storageAccessServiceProvider.overrideWithValue(storage),
        repositoryConfigServiceProvider.overrideWithValue(
          _Configs(_repository),
        ),
        backupDefaultsServiceProvider.overrideWithValue(_Defaults()),
        syncPolicyServiceProvider.overrideWithValue(_Policy()),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _Facade(_QuietRepo()),
        ),
        backupQueueControllerProvider.overrideWith(() => queue),
      ],
    );
    container.listen(folderPermissionsControllerProvider, (_, _) {});
  });

  tearDown(() async {
    FilePickerPlatform.instance = previousPicker;
    container.dispose();
    await database.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    RepositoryConfig repository = _repository,
    AppRuntimeProfile? profile,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: BackupScreen(repository: repository)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    if (profile != null) {
      container.read(appRuntimeProfileProvider);
    }
  }

  testWidgets('pick folders and start queues the chosen source folder', (
    tester,
  ) async {
    picker.directories.add('/Users/me/Documents');
    await pump(tester);

    expect(find.text('Back up'), findsOneWidget);
    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('/Users/me/Documents'), findsOneWidget);

    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(queue.requests, hasLength(1));
    expect(queue.requests.single.sources, ['/Users/me/Documents']);
    expect(queue.requests.single.backupId, 'repo-1');
    expect(queue.repositories.single.id, _repository.id);
    expect(find.text('Backup queued'), findsWidgets);
  });

  testWidgets('no folder is picked while Android hides the files', (
    tester,
  ) async {
    storage.allowed = false;
    await pump(tester);

    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(storage.requests, 1);
    expect(picker.directoryCalls, 0);
    expect(
      find.text('Allow file access for Syncter in Android settings.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('another backup brings its own plan folders and tags', (
    tester,
  ) async {
    const other = RepositoryConfig(
      id: 'repo-2',
      name: 'Second backup',
      path: '/backups/two',
    );
    final asked = <String>[];
    Future<List<SnapshotSummary>> versions(String id, String tag) async {
      asked.add(id);
      return [
        SnapshotSummary(
          id: id,
          time: DateTime(2026),
          hostname: 'mac',
          paths: const [],
          tags: [tag, ' '],
        ),
      ];
    }

    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        repositoryConfigServiceProvider.overrideWithValue(
          _Configs(_repository, const [other]),
        ),
        backupDefaultsServiceProvider.overrideWithValue(_Defaults()),
        syncPolicyServiceProvider.overrideWithValue(
          _Policy({
            'repo-1': const SyncPolicy(syncSources: ['/Users/me/Photos']),
            'repo-2': const SyncPolicy(syncSources: ['/Users/me/Work']),
          }),
        ),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) => versions('repo-1', 'home')),
        repositorySnapshotsProvider(other)
            .overrideWith((ref) => versions('repo-2', 'office')),
        backupQueueControllerProvider.overrideWith(() => queue),
      ],
    );
    await pump(tester);
    expect(find.text('/Users/me/Photos'), findsOneWidget);

    await tester.tap(find.text(_repository.name).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second backup').last);
    await tester.pumpAndSettle();

    expect(find.text('/Users/me/Photos'), findsNothing);
    expect(find.text('/Users/me/Work'), findsOneWidget);
    expect(asked, ['repo-1', 'repo-2']);

    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(queue.requests.single.sources, ['/Users/me/Work']);
    expect(queue.repositories.single.id, 'repo-2');
  });

  testWidgets('iOS source picker uses the permission picker path', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    folderPermissions.picked.add('/On My iPhone/Documents');
    picker.directories.add('/Users/me/ShouldNotUse');
    await pump(tester);

    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('/On My iPhone/Documents'), findsOneWidget);
    expect(picker.directoryCalls, 0);
    expect(folderPermissions.remembered, isEmpty);
  });

  testWidgets('only a computer excludes single files', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Advanced options'));
    await tester.pump();
    expect(
      find.text('Add files'),
      isPhonePlatform() ? findsNothing : findsOneWidget,
    );
  }, variant: TargetPlatformVariant.all());

  testWidgets('tapping Run backup with no folder shows the inline red error', (
    tester,
  ) async {
    await pump(tester);

    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();

    expect(find.text('Add at least one source folder.'), findsOneWidget);
    expect(queue.requests, isEmpty);
  });

  testWidgets('advanced options carry dry run and skip switches into the job', (
    tester,
  ) async {
    picker.directories.add('/Users/me/Documents');
    await pump(tester);

    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.tap(find.text('Advanced options'));
    await tester.pump();
    await tester.ensureVisible(find.text('Dry run'));
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(queue.requests.single.dryRun, isTrue);
    expect(queue.requests.single.sources, ['/Users/me/Documents']);
  });

  testWidgets('running state shows inline progress with Pause and Cancel', (
    tester,
  ) async {
    picker.directories.add('/Users/me/Documents');
    await pump(tester);
    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();
    await tester.pump();

    queue.update(
      'job-1',
      (job) => queue._job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.archiving,
        progress: const BackupProgress(
          running: true,
          phase: 'Indexing',
          percentDone: 0.42,
          totalFiles: 100,
          filesDone: 42,
          totalBytes: 1000,
          bytesDone: 420,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Backup in progress'), findsOneWidget);
    expect(find.text('PAUSE'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);
    expect(
      container.read(inlineActivityJobIdsProvider),
      contains('backup-job-1'),
    );

    await tester.ensureVisible(find.text('PAUSE'));
    await tester.tap(find.text('PAUSE'));
    await tester.pump();
    expect(queue.pauseCalls, ['job-1']);
    expect(find.text('Backup paused'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(
      container.read(inlineActivityJobIdsProvider),
      contains('backup-job-1'),
    );

    await tester.ensureVisible(find.text('RESUME'));
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    expect(queue.resumeCalls, ['job-1']);
    expect(find.text('Backup in progress'), findsOneWidget);

    await tester.ensureVisible(find.text('CANCEL'));
    await tester.tap(find.text('CANCEL'));
    await tester.pump();
    await tester.pump();
    expect(queue.cancelCalls, ['job-1']);
    expect(find.text('Backup failed'), findsNothing);
  });

  testWidgets('failed job Retry re-queues the same folders and options', (
    tester,
  ) async {
    picker.directories.add('/Users/me/Documents');
    await pump(tester);
    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();
    await tester.pump();

    queue.update(
      'job-1',
      (job) => queue._job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.failed,
        errorMessage: 'Connection refused',
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Backup failed'), findsOneWidget);
    await tester.ensureVisible(find.text('RETRY BACKUP'));
    await tester.tap(find.text('RETRY BACKUP'));
    await tester.pump();
    await tester.pump();

    expect(queue.requests, hasLength(2));
    expect(queue.requests.last.sources, ['/Users/me/Documents']);
    expect(queue.requests.last.backupId, 'repo-1');
  });

  testWidgets('finished backup shows the done state and the protected toast', (
    tester,
  ) async {
    picker.directories.add('/Users/me/Documents');
    await pump(tester);
    await tester.tap(find.text('Add folder'));
    await tester.pump();
    await tester.ensureVisible(find.text('RUN BACKUP'));
    await tester.tap(find.text('RUN BACKUP'));
    await tester.pump();
    await tester.pump();

    queue.update(
      'job-1',
      (job) => queue._job(
        job.id,
        job.request,
        job.repository,
        status: BackupQueueJobStatus.succeeded,
        snapshotId: 'abc123',
        resultData: const {'size': 4402341478, 'files': 1180},
        progress: const BackupProgress(totalFiles: 1180),
        finishedAt: DateTime(2026, 12, 15, 9, 41),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Backup completed'), findsOneWidget);
    expect(find.text('New version saved.'), findsOneWidget);
    expect(find.text('MacBook Pro · 4.1 GB protected'), findsOneWidget);
  });

  testWidgets(
    'standalone web validates source files without a disabled button',
    (tester) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(
            _Configs(_remoteRepository),
          ),
          backupDefaultsServiceProvider.overrideWithValue(_Defaults()),
          syncPolicyServiceProvider.overrideWithValue(_Policy()),
          selectedRepositorySessionFacadeProvider.overrideWithValue(
            _Facade(_QuietRepo()),
          ),
          backupQueueControllerProvider.overrideWith(() => queue),
          appRuntimeProfileProvider.overrideWithValue(
            AppRuntime.profileForVariant(AppVariant.webStandalone),
          ),
        ],
      );
      await pump(tester, repository: _remoteRepository);

      expect(find.text('SOURCE FILES'), findsOneWidget);
      expect(find.text('Add files'), findsWidgets);
      expect(find.text('Add folder'), findsWidgets);
      expect(find.text('No files selected'), findsOneWidget);

      await tester.ensureVisible(find.text('RUN BACKUP'));
      await tester.tap(find.text('RUN BACKUP'));
      await tester.pump();
      expect(
        find.text('Add at least one local file to upload.'),
        findsOneWidget,
      );
      expect(queue.requests, isEmpty);
    },
  );
}
