import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/activity/application/pending_transfer_store.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/data/pending_backup_store.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/app_runtime_profile_provider.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/restore/application/restore_controller.dart';
import 'package:syncter/src/features/restore/presentation/restore_screen.dart';

import '../../support/fake_storage_access.dart';

const _repository = RepositoryConfig(
  id: 'local-backup',
  name: 'MacBook Pro',
  path: '/Users/maa/Backups',
);

const _otherRepository = RepositoryConfig(
  id: 'remote-backup',
  name: 'Photos',
  path: 'bucket/photos',
  type: 's3',
  remoteName: 'r2',
);

final _snapshots = [
  SnapshotSummary(
    id: 'snapshot-new',
    time: DateTime(2026, 12, 14, 9, 41),
    paths: const ['/Users/maa/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['work'],
    fileCount: 2870,
    totalBytes: 4402341478,
  ),
  SnapshotSummary(
    id: 'snapshot-old',
    time: DateTime(2026, 12, 13, 18, 12),
    paths: const ['/Users/maa/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['photos'],
  ),
];

/// Another device's backup: it is not in this app's own list.
const _theirs = RepositoryConfig(
  id: 'theirs',
  name: 'Phone photos',
  path: '/theirs',
  type: 's3',
  remoteName: 'conn_theirs',
);

class _Picker extends FilePickerPlatform {
  final directories = <String?>[];

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (directories.isEmpty) return null;
    return directories.removeAt(0);
  }
}

class _Configs implements RepositoryConfigService {
  String? selectedId = _repository.id;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [
    _repository,
    _otherRepository,
  ];

  @override
  Future<RepositoryConfig?> getRepository(String id) async =>
      [_repository, _otherRepository].where((r) => r.id == id).firstOrNull;

  @override
  Future<RepositoryConfig?> getSelectedRepository() async =>
      selectedId == _otherRepository.id ? _otherRepository : _repository;

  @override
  Future<String?> getSelectedRepositoryId() async => selectedId;

  @override
  Future<void> setSelectedRepositoryId(String? id) async {
    selectedId = id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRepo implements FFIRepository {
  final calls = <String>[];

  /// A backup of a workspace needs an approval; a personal one never does.
  String workspaceId = '';
  Map<String, dynamic> restoreResult = const {'success': true};

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => [
    {'id': _repository.id, 'workspaceId': workspaceId},
  ];
  Completer<Map<String, dynamic>>? gate;
  bool block = false;
  Object? error;
  Map<String, dynamic> progress = {
    'active': true,
    'files_finished': 812,
    'files_total': 2870,
    'bytes_written': 1900000000,
    'bytes_total': 4402341478,
    'current_path': 'Photos/2026/IMG_4821.CR3',
  };

  Future<Map<String, dynamic>> _restoreCall() {
    final currentError = error;
    if (currentError != null) {
      error = null;
      return Future<Map<String, dynamic>>.error(currentError);
    }
    if (!block) {
      return Future.value(restoreResult);
    }
    gate = Completer<Map<String, dynamic>>();
    return gate!.future;
  }

  @override
  Future<Map<String, dynamic>> restore(
    String snapshotID,
    String dest,
    String password, {
    String overwrite = 'if-changed',
    bool dryRun = false,
    bool delete = false,
    bool confirmDelete = false,
    bool sparse = false,
    List<String> includePaths = const [],
    String resumeFile = '',
  }) {
    calls.add(
      'restore:$snapshotID:$dest:$password:$overwrite:$dryRun:$delete:$sparse',
    );
    return _restoreCall();
  }

  Map<String, dynamic> downloadResult = const {
    'local_path': '',
    'archive_name': 'Photos 2026-12-14 0941.zip',
  };

  @override
  Future<Map<String, dynamic>> extractSnapshotArchive({
    required String snapshotId,
    required String backupId,
  }) {
    calls.add('download:$snapshotId:$backupId');
    if (block) {
      gate = Completer<Map<String, dynamic>>();
      return gate!.future;
    }
    return Future.value(downloadResult);
  }

  @override
  Future<Map<String, dynamic>> exportSnapshotArchive({
    required String snapshotId,
    required String backupId,
    required String outputPath,
  }) async {
    calls.add('export:$snapshotId:$outputPath');
    return {'local_path': outputPath};
  }

  @override
  Future<Map<String, dynamic>> restoreSnapshotToDirectory({
    required String snapshotId,
    required String backupId,
    required String directoryHandleToken,
    String? destPath,
  }) async {
    calls.add('direct:$snapshotId:$directoryHandleToken:$destPath');
    return const {'success': true};
  }

  @override
  Future<Map<String, dynamic>> getExtractProgress() async {
    if (gate != null && gate!.isCompleted && progress['active'] == true) {
      return {...progress, 'active': false};
    }
    return progress;
  }

  @override
  Future<bool> cancelOperation(String kind) async {
    calls.add('cancel:$kind');
    final current = gate;
    if (current != null && !current.isCompleted) {
      current.completeError(
        const FfiException('restore cancelled', code: 'CANCELLED'),
      );
      return true;
    }
    return false;
  }

  @override
  Future<void> disconnect() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Facade implements SelectedRepositorySessionFacade {
  _Facade(this.repo);

  final _FakeRepo repo;

  @override
  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: repository,
    ffiRepository: repo,
    effectiveRemote: repository.type == 'local'
        ? 'local'
        : repository.remoteName,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemoryBackupQueue extends BackupQueueController {
  @override
  BackupQueueState build() => const BackupQueueState();
}

class _FakeFolderPermissions extends FolderPermissionService {
  // ignore: use_super_parameters
  _FakeFolderPermissions(AppDatabase database, this.statuses)
    : super(database, platform: TargetPlatform.iOS);

  final Map<String, FolderAccessStatus> statuses;
  final remembered = <String>[];
  String? pickedPath;

  @override
  Future<Map<String, FolderAccessStatus>> statusAll() async =>
      Map<String, FolderAccessStatus>.of(statuses);

  @override
  Future<FolderAccessStatus> statusFor(String path) async =>
      statuses[path] ?? FolderAccessStatus.notNeeded(path);

  @override
  Future<void> remember(String path) async {
    remembered.add(path);
  }

  @override
  Future<FolderAccessStatus?> pickFolder() async {
    final path = pickedPath;
    if (path == null) return null;
    remembered.add(path);
    return statuses[path] ??
        FolderAccessStatus(
          path: path,
          state: FolderAccessState.ok,
          resolvedPath: path,
          needsRepick: false,
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late _Picker picker;
  late FilePickerPlatform previousPicker;
  late _Configs configs;
  late _FakeRepo repo;
  late ProviderContainer container;
  late Map<String, FolderAccessStatus> folderStatuses;
  late _FakeFolderPermissions folderPermissions;
  late FakeStorageAccess storage;
  late List<SnapshotSummary> theirSnapshots;
  late int approvalChecks;
  FfiException? approvalError;
  var approvalRequired = true;
  Completer<void>? approvalGate;
  final stats = const DashboardStats(
    totalSnapshots: 2,
    totalSizeBytes: 4402341478,
    daysSinceLastBackup: 1,
    totalFileCount: 2870,
    compressionSpaceSaving: 68,
    compressionRatio: 3.125,
    statsLoaded: true,
  );

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    picker = _Picker();
    previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    configs = _Configs();
    repo = _FakeRepo();
    theirSnapshots = _snapshots;
    approvalChecks = 0;
    approvalError = null;
    approvalRequired = true;
    approvalGate = null;
    folderStatuses = <String, FolderAccessStatus>{};
    folderPermissions = _FakeFolderPermissions(database, folderStatuses);
    storage = FakeStorageAccess(allowed: true);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        storageAccessServiceProvider.overrideWithValue(storage),
        repositoryConfigServiceProvider.overrideWithValue(configs),
        selectedRepositorySessionFacadeProvider.overrideWithValue(
          _Facade(repo),
        ),
        ffiRepositoryProvider.overrideWithValue(repo),
        engineAccountProvider.overrideWith(
          (ref) => EngineAccount(
            serverUrl: () async => 'https://server.test',
            platform: 'macos',
            call: (export, input) async {
              if (export == 'AccountRestoreApprovers') {
                approvalChecks++;
                if (approvalError case final error?) throw error;
                await approvalGate?.future;
              }
              return {
                'success': true,
                'data': {
                  'required': approvalRequired,
                  'approvers': [
                    {'userId': 'u-1', 'email': 'approver@example.test'},
                  ],
                },
              };
            },
          ),
        ),
        repositoriesProvider.overrideWith(
          (ref) async => const [_repository, _otherRepository],
        ),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => _snapshots),
        repositorySnapshotsProvider(_theirs)
            .overrideWith((ref) async => theirSnapshots),
        repositorySnapshotsProvider(_otherRepository)
            .overrideWith((ref) async => const <SnapshotSummary>[]),
        repositoryStatsProvider(_repository).overrideWith((ref) async => stats),
        repositoryStatsProvider(_otherRepository)
            .overrideWith((ref) async => stats),
        backupQueueControllerProvider.overrideWith(_MemoryBackupQueue.new),
        pendingBackupStoreProvider.overrideWith(
          (ref) => PendingBackupStore(database),
        ),
        pendingTransferStoreProvider.overrideWith(
          (ref) => PendingTransferStore(
            database,
            supportDirectory: () async => Directory.systemTemp,
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    FilePickerPlatform.instance = previousPicker;
    TransferJournal.clear();
    container.dispose();
    await database.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    RepositoryConfig repository = _repository,
    String? snapshotId,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: KeyedSubtree(
            key: rootToastAnchorKey,
            child: RestoreScreen(
              repository: repository,
              initialSnapshotId: snapshotId,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> addDestination(
    WidgetTester tester, {
    String folder = '/Users/maa/Recovered',
  }) async {
    picker.directories.add(folder);
    folderPermissions.pickedPath = folder;
    final choose = find.text('Choose').last;
    await tester.ensureVisible(choose);
    await tester.tap(choose);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }

  testWidgets('pickers choose the backup, version and destination', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Dec 14, 2026 at 9:41 AM'), findsWidgets);
    expect(find.textContaining('Latest'), findsWidgets);

    // Version picker chooses the older version.
    await tester.tap(find.text('Change').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Choose a version'), findsOneWidget);
    await tester.tap(find.text('Dec 13, 2026 at 6:12 PM').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Dec 13, 2026 at 6:12 PM'), findsWidgets);

    // Backup picker lists the other backup.
    await tester.ensureVisible(find.text('Other backup'));
    await tester.tap(find.text('Other backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Choose a backup'), findsOneWidget);
    expect(find.text('MacBook Pro'), findsWidgets);
    expect(find.text('Photos'), findsWidgets);
    await tester.tap(find.text('Photos').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Destination is picked with the folder picker, never typed.
    await addDestination(tester);
    expect(find.textContaining('Recovered'), findsWidgets);
  });

  testWidgets('Android asks for file access before the recovery folder', (
    tester,
  ) async {
    await pump(tester);
    storage.allowed = false;
    await addDestination(tester);
    expect(
      find.text('Allow file access for Syncter in Android settings.'),
      findsOneWidget,
    );
    expect(picker.directories, hasLength(1));

    storage.grants = true;
    await addDestination(tester);
    expect(storage.requests, 2);
    expect(picker.directories, hasLength(1));
    expect(find.text('No folder chosen'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a version that is gone is not replaced by the newest', (
    tester,
  ) async {
    await pump(tester, snapshotId: 'deleted');
    await tester.pump();
    expect(
      find.text('The version you came from no longer exists.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Choose a version'));
    await tester.pumpAndSettle();
    expect(
      find.text('Newest first. Times are shown in your local time zone.'),
      findsOneWidget,
    );
  });

  testWidgets('review sheet shows Version, Files and To rows', (tester) async {
    await pump(tester);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Recover this backup?'), findsOneWidget);
    expect(find.text('Version'), findsOneWidget);
    expect(find.text('Files'), findsOneWidget);
    expect(find.text('2,870 · 4.1 GB'), findsOneWidget);
    expect(find.text('To'), findsOneWidget);
    expect(find.textContaining('Recovered'), findsWidgets);
    expect(find.text('Recover into a new subfolder'), findsOneWidget);
  });

  testWidgets('review sheet uses the chosen version and hides missing totals', (
    tester,
  ) async {
    await pump(tester);
    // Pick the older snapshot, which has no restic summary.
    await tester.tap(find.text('Change').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Dec 13, 2026 at 6:12 PM').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Recover this backup?'), findsOneWidget);
    expect(find.text('Files'), findsNothing);
    expect(find.text('2,870 · 4.1 GB'), findsNothing);
  });

  testWidgets('overwrite choices and toggles are passed to the restore call', (
    tester,
  ) async {
    await pump(tester);
    // The space at the end is part of the name: "Recovered" is another folder.
    await addDestination(tester, folder: '/Users/maa/Recovered ');
    await tester.ensureVisible(find.text('Advanced options'));
    await tester.tap(find.text('Advanced options'));
    await tester.pump();

    await tester.ensureVisible(find.text('Overwrite if changed'));
    await tester.tap(find.text('Overwrite if changed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Always overwrite').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.ensureVisible(find.text('Dry run'));
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    await tester.ensureVisible(find.text('Preserve sparse files'));
    await tester.tap(find.text('Preserve sparse files'));
    await tester.pump();
    await tester.ensureVisible(find.text('Delete files not in this version'));
    await tester.tap(find.text('Delete files not in this version'));
    await tester.pump();

    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('RECOVER AND DELETE'), findsOneWidget);

    await tester.tap(find.text('RECOVER AND DELETE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(repo.calls, hasLength(1));
    expect(repo.calls.single, contains(':always:true:true:true'));
    expect(repo.calls.single, matches(RegExp(r':/Users/maa/Recovered [:/]')));
  });

  testWidgets("another device's backup restores and is never selected", (
    tester,
  ) async {
    await pump(tester, repository: _theirs);
    expect(find.text("Couldn't load this backup"), findsNothing);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repo.calls.single, startsWith('restore:'));
    expect(repo.calls.single, contains(':theirs:'));
    expect(configs.selectedId, _repository.id);
  });

  testWidgets("another device's empty backup offers no backup run", (
    tester,
  ) async {
    theirSnapshots = const [];
    await pump(tester, repository: _theirs);
    expect(find.text('No versions yet'), findsOneWidget);
    expect(find.textContaining('Run a backup'), findsNothing);
  });

  testWidgets('running restore pauses, cancels and resumes in place', (
    tester,
  ) async {
    repo.block = true;
    await pump(tester);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Recovery progress'), findsOneWidget);
    expect(find.text('PAUSE'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);
    expect(container.read(inlineActivityJobIdsProvider), contains('restore'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(
      find.textContaining('Current: Photos/2026/IMG_4821.CR3'),
      findsOneWidget,
    );
    expect(container.read(inlineActivityJobIdsProvider), contains('extract'));
    expect(find.text('Recovery failed'), findsNothing);

    await tester.tap(find.text('PAUSE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Recovery paused'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);
    expect(find.text('Recovery failed'), findsNothing);
    expect(container.read(inlineActivityJobIdsProvider), contains('restore'));

    repo.block = false;
    await tester.tap(find.text('RESUME'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Recovery completed'), findsOneWidget);
    expect(
      repo.calls.where((call) => call.startsWith('restore:')),
      hasLength(2),
    );
    expect(repo.calls.last, contains(':if-changed:'));
    expect(find.textContaining('Files recovered to'), findsWidgets);
  });

  testWidgets('cancelled restore shows the cancelled toast, not a failure', (
    tester,
  ) async {
    repo.block = true;
    await pump(tester);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('CANCEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Recovery failed'), findsNothing);
    expect(
      find.text('Cancelled. Files already restored stay in place.'),
      findsOneWidget,
    );
  });

  testWidgets('failed restore shows Try again and Retry passes options again', (
    tester,
  ) async {
    repo.error = const FfiException(
      'The connection dropped while writing files.',
    );
    await pump(tester);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Recovery failed'), findsOneWidget);
    expect(find.text('Try again.'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(
      repo.calls.where((call) => call.startsWith('restore:')),
      hasLength(1),
    );
  });

  Future<void> startRestore(WidgetTester tester) async {
    await pump(tester);
    await addDestination(tester);
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> leaveRecover(WidgetTester tester) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(key: rootToastAnchorKey, body: const Text('Files')),
      ),
    ),
  );

  testWidgets('a restore that ends after leaving Recover still reports and '
      'is kept in the history', (tester) async {
    repo.block = true;
    await startRestore(tester);
    await leaveRecover(tester);
    repo.gate!.complete(const {'success': true});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(RestoreScreen), findsNothing);
    expect(find.textContaining('Files recovered to'), findsOneWidget);
    final history = await container
        .read(activityLedgerServiceProvider)
        .recent(_repository.id);
    expect(history.single.title, 'Recovery completed');
  });

  testWidgets('a restore that fails after leaving Recover still reports', (
    tester,
  ) async {
    repo.block = true;
    await startRestore(tester);
    await leaveRecover(tester);
    repo.gate!.completeError(const FfiException('The connection dropped.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Recovery failed'), findsOneWidget);
    expect(find.text('RETRY'), findsOneWidget);
    final history = await container
        .read(activityLedgerServiceProvider)
        .recent(_repository.id);
    expect(history.single.title, 'Recovery failed');

    repo.block = false;
    await tester.tap(find.text('RETRY'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      repo.calls.where((call) => call.startsWith('restore:')),
      hasLength(2),
    );
    expect(
      repo.calls.where((call) => call.startsWith('restore:')).toSet(),
      hasLength(1),
    );
    expect(find.textContaining('Files recovered to'), findsOneWidget);
    final afterRetry = await container
        .read(activityLedgerServiceProvider)
        .recent(_repository.id);
    expect(afterRetry.where((e) => e.title == 'Recovery failed'), hasLength(1));
    expect(
      afterRetry.where((e) => e.title == 'Recovery completed'),
      hasLength(1),
    );
  });

  testWidgets('a cancelled restore after leaving Recover shows one toast', (
    tester,
  ) async {
    repo.block = true;
    await startRestore(tester);
    await leaveRecover(tester);
    final cancel = container.read(restoreControllerProvider.notifier).cancel();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await cancel;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text('Cancelled. Files already restored stay in place.'),
      findsOneWidget,
    );
    expect(find.text('Recovery failed'), findsNothing);
  });

  testWidgets('a restore with missing files names them and is not completed', (
    tester,
  ) async {
    repo.restoreResult = const {
      'success': true,
      'status': 'incomplete',
      'failed_count': 4,
      'failed_files': [
        {'path': '/Users/maa/Pictures/a.jpg', 'reason': 'permission denied'},
        {'path': '/Users/maa/Pictures/b.jpg', 'reason': 'damaged data'},
        {'path': '/Users/maa/Notes/c.txt', 'reason': 'not in this version'},
      ],
    };
    await startRestore(tester);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('4 files could not be restored'), findsWidgets);
    expect(find.text('Not in this version · /Users/maa/Notes'), findsOneWidget);
    expect(find.textContaining('The other files are in'), findsWidgets);
    expect(find.text('a.jpg'), findsOneWidget);
    expect(find.text('b.jpg'), findsOneWidget);
    expect(find.text('/Users/maa/Pictures'), findsNWidgets(2));
    expect(find.text('And 1 more'), findsOneWidget);
    expect(find.text('Recovery completed'), findsNothing);
    expect(find.textContaining('Files recovered to'), findsNothing);
    final history = await container
        .read(activityLedgerServiceProvider)
        .recent(_repository.id);
    expect(history.single.title, '4 files could not be restored');
    expect(history.single.status, 'warning');
    await tester.pump(const Duration(seconds: 7));

    tester.view.physicalSize = const Size(320, 700);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('a team backup', () {
    Future<void> openReview(WidgetTester tester) async {
      repo.workspaceId = 'ws-1';
      await pump(tester);
      await addDestination(tester);
      await tester.ensureVisible(find.text('REVIEW RECOVERY'));
      await tester.tap(find.text('REVIEW RECOVERY'));
      await tester.pumpAndSettle();
    }

    testWidgets('asks for approval only after the review', (tester) async {
      await openReview(tester);
      expect(find.text('Recover this backup?'), findsOneWidget);
      await tester.tap(find.text('NOT NOW'));
      await tester.pumpAndSettle();
      expect(approvalChecks, 0);

      await tester.tap(find.text('REVIEW RECOVERY'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('RECOVER'));
      await tester.pumpAndSettle();
      expect(find.byType(RestoreApprovalScreen), findsOneWidget);
      expect(repo.calls, isEmpty);
    });

    testWidgets('options changed while the approval is checked do not count', (
      tester,
    ) async {
      approvalRequired = false;
      approvalGate = Completer<void>();
      await openReview(tester);
      await tester.tap(find.text('RECOVER'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(approvalChecks, 1);

      final delete = find.text('Delete files not in this version');
      await tester.ensureVisible(find.text('Advanced options'));
      await tester.tap(find.text('Advanced options'));
      await tester.pump();
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.ensureVisible(find.text('Dry run'));
      await tester.tap(find.text('Dry run'));
      await tester.pump();
      expect(repo.calls, isEmpty);

      approvalGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(repo.calls.single, endsWith(':if-changed:false:false:false'));
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a running restore is said before the approval', (
      tester,
    ) async {
      await openReview(tester);
      repo.block = true;
      final other = container
          .read(restoreControllerProvider.notifier)
          .performRestore('snapshot-old', '/other', repository: _repository);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('RECOVER'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(approvalChecks, 0);
      expect(repo.calls, hasLength(1));
      repo.gate!.complete(const {'success': true});
      await other;
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('Try again after a failed check repeats the same action', (
      tester,
    ) async {
      repo.workspaceId = 'ws-1';
      approvalError = const FfiException(
        'Nobody can approve restores in this workspace right now.',
        code: 'approver_missing',
      );
      await pump(tester);
      await addDestination(tester);
      final export = find.text('Export this version instead');
      await tester.ensureVisible(export);
      // Two quick taps open one review.
      await tester.tap(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text('Export this version?'), findsOneWidget);
      await tester.tap(find.text('EXPORT ANYWAY'));
      await tester.pumpAndSettle();
      expect(find.text('Export this version?'), findsNothing);
      expect(find.text("Couldn't check approval"), findsOneWidget);
      expect(
        find.text('Nobody can approve restores in this workspace right now.'),
        findsOneWidget,
      );

      await tester.tap(find.text('TRY AGAIN'));
      await tester.pumpAndSettle();
      expect(find.text('Export this version?'), findsOneWidget);
      expect(find.text('Recover this backup?'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  testWidgets('dry run shows the dry run completed message', (tester) async {
    await pump(tester);
    await addDestination(tester);
    await tester.ensureVisible(find.text('Advanced options'));
    await tester.tap(find.text('Advanced options'));
    await tester.pump();
    await tester.ensureVisible(find.text('Dry run'));
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    final review = find.text('REVIEW RECOVERY');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('RECOVER'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.text('Dry run completed. No files were written.'),
      findsOneWidget,
    );
    expect(repo.calls.single, contains(':true:false:false'));
  });

  testWidgets(
    'standalone web downloads use the download icon and no destination',
    (tester) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(configs),
          selectedRepositorySessionFacadeProvider.overrideWithValue(
            _Facade(repo),
          ),
          ffiRepositoryProvider.overrideWithValue(repo),
          repositoriesProvider.overrideWith(
            (ref) async => const [_otherRepository],
          ),
          repositorySnapshotsProvider(_otherRepository)
              .overrideWith((ref) async => _snapshots),
          repositoryStatsProvider(_otherRepository)
              .overrideWith((ref) async => stats),
          backupQueueControllerProvider.overrideWith(_MemoryBackupQueue.new),
          pendingBackupStoreProvider.overrideWith(
            (ref) => PendingBackupStore(database),
          ),
          pendingTransferStoreProvider.overrideWith(
            (ref) => PendingTransferStore(
              database,
              supportDirectory: () async => Directory.systemTemp,
            ),
          ),
          appRuntimeProfileProvider.overrideWithValue(
            AppRuntime.profileForVariant(AppVariant.webStandalone),
          ),
        ],
      );
      await pump(tester, repository: _otherRepository);

      expect(find.text('Recover into'), findsNothing);
      expect(find.text('BROWSE VERSION FILES'), findsOneWidget);
      expect(find.text('DOWNLOAD THIS VERSION'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is QuietGlyph && widget.name == 'download',
        ),
        findsWidgets,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is QuietGlyph && widget.name == 'save',
        ),
        findsNothing,
      );

      await tester.ensureVisible(find.text('DOWNLOAD THIS VERSION'));
      await tester.tap(find.text('DOWNLOAD THIS VERSION'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.text(
          'The browser did not receive a download URL for the archive.',
        ),
        findsOneWidget,
      );
      expect(repo.calls, contains('download:snapshot-new:remote-backup'));
    },
  );

  testWidgets(
    'a paused browser download finishes and hands the archive over on Resume',
    (tester) async {
      final opened = <String>[];
      const channel = MethodChannel('open_file');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            opened.add((call.arguments as Map)['file_path'] as String);
            return '{"type":0,"message":"done"}';
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(configs),
          selectedRepositorySessionFacadeProvider.overrideWithValue(
            _Facade(repo),
          ),
          ffiRepositoryProvider.overrideWithValue(repo),
          repositoriesProvider.overrideWith(
            (ref) async => const [_otherRepository],
          ),
          repositorySnapshotsProvider(_otherRepository)
              .overrideWith((ref) async => _snapshots),
          backupQueueControllerProvider.overrideWith(_MemoryBackupQueue.new),
          pendingBackupStoreProvider.overrideWith(
            (ref) => PendingBackupStore(database),
          ),
          pendingTransferStoreProvider.overrideWith(
            (ref) => PendingTransferStore(
              database,
              supportDirectory: () async => Directory.systemTemp,
            ),
          ),
          appRuntimeProfileProvider.overrideWithValue(
            AppRuntime.profileForVariant(AppVariant.webStandalone),
          ),
        ],
      );
      repo.block = true;
      await pump(tester, repository: _otherRepository);

      await tester.ensureVisible(find.text('DOWNLOAD THIS VERSION'));
      await tester.tap(find.text('DOWNLOAD THIS VERSION'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Download progress'), findsOneWidget);
      expect(find.text('PAUSE'), findsOneWidget);

      await tester.tap(find.text('PAUSE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Download paused'), findsOneWidget);
      expect(find.text('RESUME'), findsOneWidget);
      expect(opened, isEmpty);

      repo.block = false;
      repo.downloadResult = const {
        'local_path': '/tmp/Photos 2026-12-14 0941.zip',
        'archive_name': 'Photos 2026-12-14 0941.zip',
        'skipped_count': 2,
      };
      await tester.tap(find.text('RESUME'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));

      expect(
        repo.calls.where((call) => call.startsWith('download:')),
        hasLength(2),
      );
      expect(opened, ['/tmp/Photos 2026-12-14 0941.zip']);
      expect(
        find.text('Prepared Photos 2026-12-14 0941.zip for download.'),
        findsOneWidget,
      );
      expect(
        find.text(
          "2 special files can't be stored in a ZIP file and were left out.",
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'standalone web with folder restore shows the Recovery folder picker',
    (tester) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(configs),
          selectedRepositorySessionFacadeProvider.overrideWithValue(
            _Facade(repo),
          ),
          ffiRepositoryProvider.overrideWithValue(repo),
          repositoriesProvider.overrideWith(
            (ref) async => const [_otherRepository],
          ),
          repositorySnapshotsProvider(_otherRepository)
              .overrideWith((ref) async => _snapshots),
          repositoryStatsProvider(_otherRepository)
              .overrideWith((ref) async => stats),
          backupQueueControllerProvider.overrideWith(_MemoryBackupQueue.new),
          pendingBackupStoreProvider.overrideWith(
            (ref) => PendingBackupStore(database),
          ),
          appRuntimeProfileProvider.overrideWithValue(
            AppRuntime.profileForVariant(
              AppVariant.webStandalone,
              supportsBrowserRestoreDirectoriesFeature: true,
            ),
          ),
        ],
      );
      await pump(tester, repository: _otherRepository);

      expect(find.text('Recovery folder'), findsOneWidget);
      expect(find.text('No folder selected'), findsOneWidget);
      expect(find.text('DOWNLOAD THIS VERSION'), findsWidgets);
    },
  );

  testWidgets('lost recovery folder shows the choose-again banner', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    folderStatuses['/Users/maa/Recovered'] = const FolderAccessStatus(
      path: '/Users/maa/Recovered',
      state: FolderAccessState.gone,
      needsRepick: true,
    );
    await pump(tester);
    await addDestination(tester);
    expect(find.text('Choose the folder again'), findsOneWidget);
    expect(find.text('iPhone ended access to “Recovered”.'), findsOneWidget);
    expect(find.text('CHOOSE'), findsOneWidget);
    expect(folderPermissions.remembered, contains('/Users/maa/Recovered'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
