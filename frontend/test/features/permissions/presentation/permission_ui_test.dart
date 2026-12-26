import 'package:drift/native.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/platform/user_home.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_glow_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/account/presentation/gate_ui.dart';
import 'package:syncter/src/features/activity/application/latest_run_providers.dart';
import 'package:syncter/src/features/activity/domain/latest_run.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_plan_screen.dart';
import 'package:syncter/src/features/dashboard/application/device_condition_changes.dart';
import 'package:syncter/src/features/dashboard/application/device_name_provider.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    show ActivityFeedItem, activityFeedProvider;
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/permissions/application/folder_permissions_controller.dart';
import 'package:syncter/src/features/permissions/data/folder_permission_service.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/folder_access.dart';
import 'package:syncter/src/features/permissions/domain/storage_access.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'Work files',
  path: '/Users/alex/Work',
);

const _stats = DashboardStats(
  totalSnapshots: 12,
  totalSizeBytes: 24 * 1024 * 1024 * 1024,
  daysSinceLastBackup: 0,
  lastBackupTime: null,
  totalFileCount: 1180,
  compressionSpaceSaving: 68,
  statsLoaded: true,
);

class _FakeQueue extends BackupQueueController {
  _FakeQueue(this.initial);
  final BackupQueueState initial;
  final enqueued = <BackupRequest>[];
  final pausedIds = <String>[];

  @override
  BackupQueueState build() => initial;

  @override
  Future<String> enqueue(
    BackupRequest request, {
    required RepositoryConfig repository,
  }) async {
    enqueued.add(request);
    return 'next-job';
  }

  @override
  void pause(String jobId) {
    pausedIds.add(jobId);
    state = state.copyWith(
      jobs: [
        for (final job in state.jobs)
          job.id == jobId
              ? job.copyWith(
                  status: BackupQueueJobStatus.cancelled,
                  paused: true,
                )
              : job,
      ],
    );
  }
}

class _Conditions extends DeviceConditions {
  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => null;
}

class _FakeStorage extends StorageAccessService {
  _FakeStorage(this.value) : super(platform: TargetPlatform.android);

  StorageAccessStatus value;
  int requests = 0;
  int appSettings = 0;

  @override
  Future<StorageAccessStatus> status() async => value;

  @override
  Future<StorageAccessStatus> request() async {
    requests++;
    return value;
  }

  @override
  Future<void> openAppSettings() async {
    appSettings++;
  }

  @override
  Future<String?> protectedFolderName(String path) async =>
      StorageAccessService.protectedFolderNameSync(path);
}

class _FakeFolderPermissions extends FolderPermissionService {
  // ignore: use_super_parameters
  _FakeFolderPermissions(AppDatabase database, this.statuses, {this.picked})
    : super(database, platform: TargetPlatform.iOS);

  final Map<String, FolderAccessStatus> statuses;
  String? picked;
  int picks = 0;

  @override
  Future<Map<String, FolderAccessStatus>> statusAll() async =>
      Map<String, FolderAccessStatus>.of(statuses);

  @override
  Future<FolderAccessStatus> statusFor(String path) async =>
      statuses[path] ?? FolderAccessStatus.notNeeded(path);

  @override
  Future<void> remember(String path) async {}

  @override
  Future<FolderAccessStatus?> pickFolder() async {
    picks++;
    final path = picked;
    if (path == null) return null;
    return FolderAccessStatus(
      path: path,
      state: FolderAccessState.ok,
      resolvedPath: path,
      needsRepick: false,
    );
  }
}

class _Picker extends FilePickerPlatform {
  _Picker(this.directories);
  final List<String?> directories;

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

BackupQueueJob _job({
  String id = 'job-1',
  required BackupQueueJobStatus status,
  Object? error,
  int skippedCount = 0,
  List<BackupPathIssue> skipped = const [],
  List<String> emptySources = const [],
  bool allExcluded = false,
  DateTime? finishedAt,
}) => BackupQueueJob(
  id: id,
  repository: _repository,
  request: const BackupRequest(
    sources: ['/Users/alex/Work'],
    backupId: 'test-password',
  ),
  status: status,
  error: error,
  skippedCount: skippedCount,
  skipped: skipped,
  emptySources: emptySources,
  allExcluded: allExcluded,
  finishedAt: finishedAt,
  createdAt: DateTime(2026, 12, 16, 9, 41),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  late AppDatabase database;
  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
  });
  tearDown(() async {
    await database.close();
  });

  Future<void> pumpDashboard(
    WidgetTester tester, {
    required _FakeQueue queue,
    Size size = const Size(390, 1400),
    Brightness brightness = Brightness.dark,
    StorageAccessService? storage,
    FolderPermissionService? folderPermissions,
    IcloudDownloadState? icloud,
    SyncPolicy policy = const SyncPolicy(),
    Object? statsError,
    String deviceName = 'Work files',
    double textScale = 1,
    LatestBackupRun? latestRun,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoriesProvider.overrideWith((ref) async => const [_repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => _repository.id,
        ),
        repositoryStatsProvider(_repository).overrideWith((ref) async {
          if (statsError != null) throw statsError;
          return _stats;
        }),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => const <SnapshotSummary>[]),
        recentFilesProvider(_repository).overrideWith((ref) async => const []),
        activityFeedProvider(_repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
        backupQueueControllerProvider.overrideWith(() => queue),
        latestBackupRunProvider(_repository.id)
            .overrideWith((ref) async => latestRun),
        backupPolicyProvider(_repository.id)
            .overrideWith((ref) async => policy),
        deviceConditionsProvider.overrideWithValue(_Conditions()),
        deviceConditionChangesProvider.overrideWith(
          (ref) => const Stream<int>.empty(),
        ),
        deviceNameLookupProvider.overrideWith(
          (ref) =>
              () async => deviceName,
        ),
        if (storage != null)
          storageAccessServiceProvider.overrideWithValue(storage),
        if (folderPermissions != null)
          folderPermissionServiceProvider.overrideWithValue(folderPermissions),
        if (icloud != null)
          icloudDownloadControllerProvider.overrideWithValue(icloud),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: brightness,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const DashboardScreen(embedded: true),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('skipped card opens the list sheet and shows Always skip', (
    tester,
  ) async {
    final home = userHomeDirectory() ?? '/Users/alex';
    final skipped = [
      BackupPathIssue(path: '$home/Work/Mail/Outlook.pst', reason: 'in_use'),
      BackupPathIssue(
        path: '$home/Work/HR/salaries.xlsx',
        reason: 'permission',
      ),
      BackupPathIssue(path: '$home/Work/draft.docx', reason: 'missing'),
    ];
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.succeeded,
            skippedCount: 3,
            finishedAt: DateTime(2026, 12, 16, 9, 41),
            skipped: skipped,
          ),
        ],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      latestRun: LatestBackupRun(
        finishedAt: DateTime(2026, 12, 16, 9, 41),
        skippedCount: 3,
        skipped: skipped,
      ),
    );

    expect(find.text('FILES SKIPPED'), findsOneWidget);
    expect(find.text('Backed up,\n3 files skipped'), findsOneWidget);
    expect(tester.getSize(find.byType(ToneGlowCard)), const Size(342, 196));
    final cardTitle = tester.widget<Text>(
      find.text('Backed up,\n3 files skipped'),
    );
    expect(cardTitle.style?.fontSize, 22);
    expect(cardTitle.style?.height, closeTo(27 / 22, 0.001));
    final viewFiles = tester.getRect(find.text('VIEW FILES'));
    expect(viewFiles.height, greaterThan(0));
    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text('VIEW FILES'),
              matching: find.byType(ToneButton),
            ),
          )
          .width,
      closeTo(138, 1),
    );
    expect(find.text('VIEW FILES'), findsOneWidget);
    expect(find.textContaining('files skipped'), findsWidgets);
    await tester.ensureVisible(find.text('VIEW FILES'));
    await tester.tap(find.text('VIEW FILES'));
    await tester.pumpAndSettle();

    expect(find.text('3 files skipped'), findsOneWidget);
    expect(find.text('The rest of Work files is backed up.'), findsOneWidget);
    expect(find.text('Outlook.pst'), findsOneWidget);
    expect(find.text('Open in another app · ~/Work/Mail'), findsOneWidget);
    expect(find.text('No permission · ~/Work/HR'), findsOneWidget);
    expect(find.text('Deleted during the backup · ~/Work'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Always skip these files'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop skipped list opens in the side panel', (tester) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.succeeded,
            skippedCount: 3,
            skipped: const [
              BackupPathIssue(
                path: '/Users/alex/Work/Mail/Outlook.pst',
                reason: 'in_use',
              ),
            ],
          ),
        ],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      size: const Size(1440, 900),
      latestRun: LatestBackupRun(
        finishedAt: DateTime(2026, 12, 16, 9, 41),
        skippedCount: 3,
        skipped: const [
          BackupPathIssue(
            path: '/Users/alex/Work/Mail/Outlook.pst',
            reason: 'in_use',
          ),
        ],
      ),
    );

    expect(find.text('Backed up,\n3 files skipped'), findsOneWidget);
    expect(tester.getSize(find.byType(ToneGlowCard)), const Size(520, 200));
    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text('VIEW FILES'),
              matching: find.byType(ToneButton),
            ),
          )
          .width,
      closeTo(152, 1),
    );
    await tester.tap(find.text('VIEW FILES'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSidePanelKey), findsOneWidget);
    expect(tester.getSize(find.byKey(toneSidePanelKey)).width, 440);
    expect(find.text('3 files skipped'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Always skip these files'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unreadable folder card opens the folder sheet', (tester) async {
    final home = userHomeDirectory() ?? '/Users/alex';
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.failed,
            error: FfiException(
              'raw',
              code: 'SOURCE_UNREADABLE',
              data: {
                'unreadable': [
                  {'path': '$home/Work/HR', 'reason': 'permission'},
                  {
                    'path': '$home/Shortcut',
                    'reason': 'link',
                    'target': '$home/Work/Photos',
                  },
                ],
              },
            ),
          ),
        ],
      ),
    );
    await pumpDashboard(tester, queue: queue);

    expect(find.text('BACKUP STOPPED'), findsOneWidget);
    expect(find.text("A folder can't\nbe read"), findsOneWidget);
    expect(find.text('Nothing was saved.\nWork files'), findsOneWidget);
    await tester.ensureVisible(find.text('VIEW FOLDER'));
    await tester.tap(find.text('VIEW FOLDER'));
    await tester.pumpAndSettle();
    expect(find.text("2 folders can't be read"), findsOneWidget);
    expect(find.text('Shortcut'), findsOneWidget);
    expect(
      find.text('This is a link. Choose ~/Work/Photos instead'),
      findsOneWidget,
    );
    expect(
      find.text('Nothing was saved, so your last version is safe.'),
      findsOneWidget,
    );
    expect(find.text('HR'), findsOneWidget);
    expect(find.text('No permission · ~/Work/HR'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(find.text('Change folders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty folder and filters-excluded cards', (tester) async {
    final emptyQueue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.failed,
            error: const FfiException(
              'raw',
              code: 'SOURCE_EMPTY',
              data: {
                'empty_sources': ['/Users/alex/Work'],
              },
            ),
          ),
        ],
      ),
    );
    await pumpDashboard(tester, queue: emptyQueue);
    expect(find.text('NOTHING SAVED'), findsOneWidget);
    expect(find.text('This folder\nhas no files'), findsOneWidget);
    expect(find.text('CHOOSE FOLDER'), findsOneWidget);
    expect(
      tester.getRect(find.text('This folder\nhas no files')).height,
      greaterThan(40),
    );
    await tester.pumpWidget(const SizedBox.shrink());

    final filterQueue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.failed,
            allExcluded: true,
            error: const FfiException(
              'raw',
              code: 'SOURCE_EMPTY',
              data: {'all_excluded': true},
            ),
          ),
        ],
      ),
    );
    await pumpDashboard(tester, queue: filterQueue);
    expect(find.text('NOTHING SAVED'), findsOneWidget);
    expect(find.text('Your filters\nexclude every file'), findsOneWidget);
    expect(find.text('EDIT FILTERS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android file access notice and still-off state', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final storage = _FakeStorage(
      const StorageAccessStatus.denied(usesAllFilesSettings: true),
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        storageAccessServiceProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: BackupPlanScreen(
            repository: _repository,
            firstRun: true,
            onDone: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(find.text('Allow access to your files'), findsOneWidget);
    expect(
      find.text('Android hides your folders until you allow it.'),
      findsOneWidget,
    );
    expect(find.text('ALLOW'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Pictures'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
    final continueButton = tester.widget<ToneButton>(
      find.byWidgetPredicate(
        (widget) => widget is ToneButton && widget.label == 'Continue',
      ),
    );
    expect(continueButton.onPressed, isNull);

    await tester.tap(find.text('ALLOW'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(storage.requests, 1);
    expect(find.text('File access is still off'), findsOneWidget);
    expect(
      find.text('In Android settings, turn on “All files access” for Syncter.'),
      findsOneWidget,
    );
    expect(find.text('SETTINGS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('protected Android folder cannot be added', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker(['/storage/emulated/0/Android/data']);
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final storage = _FakeStorage(const StorageAccessStatus.granted());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        storageAccessServiceProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: BackupPlanScreen(
            repository: _repository,
            firstRun: true,
            onDone: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.ensureVisible(find.byType(GateSecondaryButton));
    await tester.tap(find.byType(GateSecondaryButton));
    await tester.pumpAndSettle();

    expect(find.text("This folder can't be backed up"), findsOneWidget);
    expect(
      find.text(
        'Android does not let apps read “Android/data”. Choose another folder.',
      ),
      findsOneWidget,
    );
    expect(find.text('No folders yet.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('waiting for file access card and row subtitle', (tester) async {
    final storage = _FakeStorage(
      const StorageAccessStatus.denied(usesAllFilesSettings: true),
    );
    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      storage: storage,
    );

    expect(find.text('BACKUPS STOPPED'), findsOneWidget);
    expect(find.text('File access\nis off'), findsOneWidget);
    expect(find.text('Allow it again to keep\nbacking up.'), findsOneWidget);
    expect(find.text('ALLOW ACCESS'), findsOneWidget);
    expect(find.text('This device · Waiting for file access'), findsOneWidget);
    await tester.ensureVisible(find.text('ALLOW ACCESS'));
    await tester.tap(find.text('ALLOW ACCESS'));
    await tester.pump();
    expect(storage.requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iPhone lost folder card and Choose folder action', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const source = '/Users/alex/Work';
    final fake = _FakeFolderPermissions(database, {
      source: const FolderAccessStatus(
        path: source,
        state: FolderAccessState.gone,
        needsRepick: true,
      ),
    }, picked: '/Users/alex/WorkRenewed');
    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      folderPermissions: fake,
      icloud: const IcloudDownloadState.idle(),
      policy: const SyncPolicy(syncSources: [source]),
    );

    expect(find.text('BACKUPS STOPPED'), findsOneWidget);
    expect(find.text('Choose the\nfolder again'), findsOneWidget);
    expect(find.text('iPhone ended access to “Work”.'), findsOneWidget);
    expect(find.text('CHOOSE FOLDER'), findsOneWidget);
    expect(find.text('This device · Choose the folder again'), findsOneWidget);
    await tester.ensureVisible(find.text('CHOOSE FOLDER'));
    await tester.tap(find.text('CHOOSE FOLDER'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    expect(fake.picks, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iCloud card shows download progress and Pause', (tester) async {
    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      icloud: const IcloudDownloadState(
        running: true,
        downloaded: 12,
        total: 40,
      ),
    );

    expect(find.text('BACKING UP'), findsOneWidget);
    expect(find.text('Getting files\nfrom iCloud'), findsOneWidget);
    expect(find.text('12 of 40 downloaded'), findsOneWidget);
    expect(find.text('PAUSE'), findsOneWidget);
    expect(find.byType(ToneProgressBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iCloud Pause pauses the job and shows the paused card', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final queue = _FakeQueue(
      BackupQueueState(
        activeJobId: 'job-1',
        jobs: [_job(status: BackupQueueJobStatus.connecting)],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      icloud: const IcloudDownloadState(
        running: true,
        downloaded: 12,
        total: 40,
      ),
    );

    await tester.ensureVisible(find.text('PAUSE'));
    await tester.tap(find.text('PAUSE'));
    await tester.pump();
    expect(queue.pausedIds, ['job-1']);
    expect(find.text('PAUSED'), findsOneWidget);
    expect(find.text('Resume to continue.'), findsOneWidget);
    expect(find.text('RESUME'), findsOneWidget);
    expect(find.textContaining('failed'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a clean backup after a failed one clears the failed card', (
    tester,
  ) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            id: 'failed-job',
            status: BackupQueueJobStatus.failed,
            error: const FfiException('raw', code: 'PERMISSION_DENIED'),
          ),
          _job(
            id: 'clean-job',
            status: BackupQueueJobStatus.succeeded,
            finishedAt: DateTime(2026, 12, 16, 9, 41),
          ),
        ],
      ),
    );
    await pumpDashboard(tester, queue: queue);

    expect(find.text('PROTECTED'), findsOneWidget);
    expect(find.text('BACKUPS STOPPED'), findsNothing);
    expect(find.textContaining('needs attention'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a skipped backup after a failed one shows skipped, not failed', (
    tester,
  ) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            id: 'failed-job',
            status: BackupQueueJobStatus.failed,
            error: const FfiException('raw', code: 'SOURCE_UNREADABLE'),
          ),
          _job(
            id: 'skipped-job',
            status: BackupQueueJobStatus.succeeded,
            skippedCount: 3,
            finishedAt: DateTime(2026, 12, 16, 9, 41),
          ),
        ],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      latestRun: LatestBackupRun(
        finishedAt: DateTime(2026, 12, 16, 9, 41),
        skippedCount: 3,
      ),
    );

    expect(find.text('FILES SKIPPED'), findsOneWidget);
    expect(find.text('Backed up,\n3 files skipped'), findsOneWidget);
    expect(find.text('BACKUP STOPPED'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a server in the home network that gives no answer', (
    tester,
  ) async {
    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      statsError: const FfiException(
        'raw local network',
        code: 'LOCAL_NETWORK_DENIED',
      ),
    );

    expect(find.text('OFFLINE'), findsOneWidget);
    expect(find.text("Work files can't\nbe reached"), findsOneWidget);
    expect(
      find.text('Check that it is on.\nAllow Local Network in Settings.'),
      findsOneWidget,
    );
    expect(find.text('OPEN SETTINGS'), findsOneWidget);
    expect(find.text('RETRY'), findsOneWidget);
    expect(find.text("This device · Can't be reached"), findsOneWidget);
    expect(find.text('1 backup needs attention'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone row shows device name and smartphone icon', (
    tester,
  ) async {
    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      deviceName: 'Pixel 9',
    );
    expect(find.text('Pixel 9'), findsWidgets);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ToneTile && widget.icon == 'smartphone',
      ),
      findsWidgets,
    );
    await tester.pumpWidget(const SizedBox.shrink());

    await pumpDashboard(
      tester,
      queue: _FakeQueue(const BackupQueueState()),
      size: const Size(1440, 900),
      deviceName: 'Pixel 9',
    );
    expect(find.text('Work files'), findsWidgets);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is ToneTile && widget.icon == 'laptop',
      ),
      findsWidgets,
    );
  });

  testWidgets('changed permission cards fit 320 px at 1.3x text scale', (
    tester,
  ) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.failed,
            error: const FfiException(
              'raw',
              code: 'SOURCE_UNREADABLE',
              data: {
                'unreadable': [
                  {'path': '/Users/alex/Work/HR', 'reason': 'permission'},
                ],
              },
            ),
          ),
        ],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      size: const Size(320, 900),
      textScale: 1.3,
    );
    expect(find.text("A folder can't\nbe read"), findsOneWidget);
    expect(find.text('VIEW FOLDER'), findsOneWidget);
    await tester.ensureVisible(find.text('VIEW FOLDER'));
    await tester.tap(find.text('VIEW FOLDER'));
    await tester.pumpAndSettle();
    expect(find.text("1 folder can't be read"), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iPhone first run uses the native folder picker', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final fake = _FakeFolderPermissions(
      database,
      const {},
      picked: '/On My iPhone/Work',
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        folderPermissionServiceProvider.overrideWithValue(fake),
      ],
    );
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: BackupPlanScreen(
            repository: _repository,
            firstRun: true,
            onDone: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.text('Camera'), findsNothing);
    expect(find.text('Suggested'), findsNothing);
    await tester.tap(find.byType(GateSecondaryButton));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(fake.picks, 1);
    expect(find.text('Work'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('skipped card fits 320 px at 1.3x text scale', (tester) async {
    final queue = _FakeQueue(
      BackupQueueState(
        jobs: [
          _job(
            status: BackupQueueJobStatus.succeeded,
            skippedCount: 3,
            skipped: const [
              BackupPathIssue(
                path: '/Users/alex/Work/Mail/Outlook.pst',
                reason: 'in_use',
              ),
            ],
          ),
        ],
      ),
    );
    await pumpDashboard(
      tester,
      queue: queue,
      size: const Size(320, 900),
      textScale: 1.3,
      latestRun: LatestBackupRun(
        finishedAt: DateTime(2026, 12, 16, 9, 41),
        skippedCount: 3,
        skipped: const [
          BackupPathIssue(
            path: '/Users/alex/Work/Mail/Outlook.pst',
            reason: 'in_use',
          ),
        ],
      ),
    );
    expect(find.text('Backed up,\n3 files skipped'), findsOneWidget);
    expect(find.text('VIEW FILES'), findsOneWidget);
    await tester.ensureVisible(find.text('VIEW FILES'));
    await tester.tap(find.text('VIEW FILES'));
    await tester.pumpAndSettle();
    expect(find.text('3 files skipped'), findsOneWidget);
    expect(find.text('TRY AGAIN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android backup plan notice fits 320 px at 1.3x text scale', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final storage = _FakeStorage(
      const StorageAccessStatus.denied(usesAllFilesSettings: true),
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        storageAccessServiceProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(container.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: BackupPlanScreen(
            repository: _repository,
            firstRun: true,
            onDone: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.text('Allow access to your files'), findsOneWidget);
    expect(find.text('ALLOW'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
