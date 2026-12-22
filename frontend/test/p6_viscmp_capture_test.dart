import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/ffi/repository.dart'
    show BackupPathIssue, BackupProgress, BackupRequest;
import 'package:syncter/src/core/database/app_database.dart'
    hide Connection, SyncJob;
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/platform/user_home.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_icons.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';
import 'package:syncter/src/features/activity/application/latest_run_providers.dart';
import 'package:syncter/src/features/activity/domain/latest_run.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/diff_result.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart'
    as activity;
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/version_history_screen.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_run_history.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_scheduler.dart';
import 'package:syncter/src/features/folder_sync/data/folder_sync_metadata_sync_service.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_empty_side.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart' as fs;
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';
import 'package:syncter/src/features/setup/presentation/setup_screen.dart';
import 'package:syncter/src/features/sharing/presentation/shares_screen.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    show SyncJob, SyncJobStatus, SyncMode;
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';
import 'package:syncter/src/features/sync/presentation/sync_settings_screen.dart';

import 'support/layout_dump.dart';
import 'support/text_fit.dart';

/// Capture target: `--dart-define=P6_CAPTURE_DIR=<dir>`. Without it the test
/// only proves the scenes pump, so a normal `flutter test` writes nothing.
const _captureDir = String.fromEnvironment('P6_CAPTURE_DIR');

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
);

const _captureKey = Key('p6-capture');

/// The backup the designs draw: the phone's own backup.
/// Its paths sit under the real home folder, so `friendlyFolderPath` renders
/// them the way the designs write them (`~/Pictures`).
final _home = userHomeDirectory() ?? '/Users/me';

/// The design's sample rules line ("Never backs up 3 paths ·
/// Follows .gitignore").
const _boardRules = ExcludeRules(
  entries: [
    ExcludeEntry.path('~/Videos/raw'),
    ExcludeEntry.pattern('*.tmp'),
    ExcludeEntry.pattern('node_modules'),
  ],
  followGitignore: true,
);

final _phoneRepository = RepositoryConfig(
  id: 'repo-phone',
  name: 'iPhone',
  path: '$_home/Backups/syncter',
  excludeRules: _boardRules,
);

/// The "no exclude rules" state.
final _phoneRepositoryNoRules = RepositoryConfig(
  id: 'repo-phone',
  name: 'iPhone',
  path: '$_home/Backups/syncter',
);

/// The desktop backup: the design names it after the computer.
final _desktopRepository = RepositoryConfig(
  id: 'repo-desktop',
  name: 'MacBook Pro',
  path: '$_home/Backups/syncter',
  excludeRules: _boardRules,
);

final _desktopRepositoryNoRules = RepositoryConfig(
  id: 'repo-desktop',
  name: 'MacBook Pro',
  path: '$_home/Backups/syncter',
);

/// Design facts: 12 versions, Today, 24.6 GB, 68 % saved.
final _phoneStats = DashboardStats(
  totalSnapshots: 12,
  totalSizeBytes: 26424111765,
  daysSinceLastBackup: 0,
  lastBackupTime: DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
    9,
    41,
  ),
  totalFileCount: 12480,
  compressionSpaceSaving: 68,
  compressionRatio: 1.56,
  statsLoaded: true,
);

/// Design GROUPS: five paths with 12 / 8 / 5 / 4 / 3 versions, the newest of
/// each 3 h, 1 d, 2 d, 6 d and 12 d old, so the design's relative meta labels
/// come out of the real clock. The first four carry the `photos` tag, so the
/// design's "filtered" state (Host: iPhone, Tag: photos) keeps its four rows.
/// [limit] trims the number of groups: the running design draws three.
/// [skip] drops leading groups: the "scrolled to the end" designs start at
/// ~/Desktop.
List<SnapshotSummary> _phoneSnapshots({int limit = 5, int skip = 0}) {
  final now = DateTime.now();
  const counts = [12, 8, 5, 4, 3];
  const names = ['Pictures', 'Documents', 'Desktop', 'Music', 'Movies'];
  const ages = [
    Duration(hours: 3),
    Duration(days: 1),
    Duration(days: 2),
    Duration(days: 6),
    Duration(days: 12),
  ];
  final snapshots = <SnapshotSummary>[];
  for (var g = skip; g < counts.length && g - skip < limit; g++) {
    for (var v = 0; v < counts[g]; v++) {
      snapshots.add(
        SnapshotSummary(
          id: 'snap-$g-$v',
          time: now.subtract(ages[g]).subtract(Duration(hours: 7 * v)),
          paths: ['$_home/${names[g]}'],
          hostname: 'iPhone',
          tags: g < 4 ? const ['photos'] : const [],
        ),
      );
    }
  }
  return snapshots;
}

/// Design six paths (12 / 8 / 5 / 4 / 3 / 2 versions) on the computer.
/// [limit] trims the groups: the running design draws four.
List<SnapshotSummary> _desktopSnapshots({int limit = 6}) {
  final now = DateTime.now();
  const counts = [12, 8, 5, 4, 3, 2];
  const names = [
    'Pictures',
    'Documents',
    'Desktop',
    'Music',
    'Movies',
    'Downloads',
  ];
  const ages = [
    Duration(hours: 3),
    Duration(days: 1),
    Duration(days: 2),
    Duration(days: 6),
    Duration(days: 12),
    Duration(days: 17),
  ];
  final snapshots = <SnapshotSummary>[];
  for (var g = 0; g < counts.length && g < limit; g++) {
    for (var v = 0; v < counts[g]; v++) {
      snapshots.add(
        SnapshotSummary(
          id: 'dsnap-$g-$v',
          time: now.subtract(ages[g]).subtract(Duration(hours: 7 * v)),
          paths: ['$_home/${names[g]}'],
          hostname: 'MacBook Pro',
          // The desktop "filters active" design keeps five tagged groups.
          tags: g < 5 ? const ['photos'] : const [],
        ),
      );
    }
  }
  return snapshots;
}

/// Eight versions of one group, labelled the way the version rows date them.
List<SnapshotSummary> _versionSnapshots({String host = 'iPhone'}) {
  const stamps = [
    [12, 14, 9, 41],
    [12, 13, 18, 20],
    [12, 12, 8, 2],
    [12, 8, 19, 15],
    [12, 5, 9, 10],
    [11, 30, 9, 5],
    [11, 24, 18, 48],
    [11, 18, 8, 30],
  ];
  final year = DateTime.now().year;
  return [
    for (final (i, stamp) in stamps.indexed)
      SnapshotSummary(
        id: 'version-$i',
        time: DateTime(year, stamp[0], stamp[1], stamp[2], stamp[3]),
        paths: ['$_home/Pictures'],
        hostname: host,
        tags: i == 0 || i == 2 ? const ['photos'] : const [],
      ),
  ];
}

SnapshotGroup _versionGroup() =>
    SnapshotGroup.groupSnapshots(_versionSnapshots()).first;

/// Design problems sheet: the three ignore-file problems it lists.
final _phoneProblems = [
  IgnoreProblem(
    file: '$_home/Work/.gitignore',
    kind: IgnoreProblemKind.invalidLine,
    line: 3,
  ),
  IgnoreProblem(
    file: '$_home/Work/.stignore',
    kind: IgnoreProblemKind.unreadable,
  ),
  IgnoreProblem(
    file: '$_home/Work/sub/.stignore',
    kind: IgnoreProblemKind.includeCycle,
    include: 'shared.ignore',
  ),
];

/// Dashboard providers the scenes need, on top of the defaults
/// [runScene] installs.
List<Override> _dashboardOverrides(
  RepositoryConfig repository, {
  LatestBackupRun? latestRun,
  List<SnapshotSummary>? snapshots,
}) => [
  repositoryStatsProvider(repository).overrideWith((ref) async => _phoneStats),
  repositorySnapshotsProvider(repository)
      .overrideWith((ref) async => snapshots ?? _phoneSnapshots()),
  if (latestRun != null)
    latestBackupRunProvider(repository.id)
        .overrideWith((ref) async => latestRun),
];

/// The "running" queue: the design's active backup. The cleanup
/// queued behind it comes from the runner's waiting-cleanup state instead.
class _FixedQueue extends BackupQueueController {
  _FixedQueue(this.fixedState);

  final BackupQueueState fixedState;

  @override
  BackupQueueState build() => fixedState;
}

/// Cleanups the runner holds back for a backup or sync.
class _FixedWaitingCleanups extends WaitingCleanups {
  _FixedWaitingCleanups(this.fixed);

  final List<WaitingCleanup> fixed;

  @override
  List<WaitingCleanup> build() => fixed;
}

/// On a backup's own page the waiting cleanup is that backup's: the designs read
/// "Cleanup · iPhone" and "Cleanup · MacBook Pro".
WaitingCleanup _waitingCleanupFor(RepositoryConfig repository) =>
    WaitingCleanup.fromRepository(repository);

BackupQueueState _runningQueue(RepositoryConfig repository) => BackupQueueState(
  jobs: [
    BackupQueueJob(
      id: 'queue-active',
      repository: repository,
      request: BackupRequest(
        sources: ['$_home/Pictures'],
        backupId: 'test-password',
      ),
      status: BackupQueueJobStatus.archiving,
      progress: const BackupProgress(
        percentDone: 0.18,
        filesDone: 214,
        totalFiles: 1180,
        secondsRemaining: 360,
      ),
      createdAt: DateTime.now(),
    ),
  ],
  activeJobId: 'queue-active',
);

/// Opens the filters behind the search-field icon.
Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Filters'));
  await tester.pumpAndSettle();
  if (find.byKey(toneSheetKey).evaluate().isEmpty &&
      find.byKey(toneSidePanelKey).evaluate().isEmpty) {
    final tooltips = find.byTooltip('Filters').evaluate().length;
    throw StateError('filters sheet did not open (tooltip matches: $tooltips)');
  }
}

/// Picks Host and Tag in the open filters sheet, the design's filtered state.
/// Works with the collapsed rows the design draws and with the older sheet
/// that lists every option at once.
Future<void> _pickHostAndTag(
  WidgetTester tester, {
  required String host,
}) async {
  await _openFilters(tester);
  final container = find.byKey(toneSheetKey).evaluate().isNotEmpty
      ? find.byKey(toneSheetKey)
      : find.byKey(toneSidePanelKey);

  Future<void> pick(String row, String option) async {
    final visible = find.descendant(of: container, matching: find.text(option));
    if (visible.evaluate().isEmpty) {
      for (final label in [row, row.toUpperCase()]) {
        final rowFinder = find.descendant(
          of: container,
          matching: find.text(label),
        );
        if (rowFinder.evaluate().isEmpty) continue;
        await tester.tap(rowFinder.last);
        await tester.pumpAndSettle();
        break;
      }
    }
    await tester.tap(
      find.descendant(of: container, matching: find.text(option)).last,
    );
    await tester.pumpAndSettle();
  }

  await pick('Host', host);
  await pick('Tag', 'photos');
  for (final label in ['Done', 'DONE']) {
    final done = find.descendant(of: container, matching: find.text(label));
    if (done.evaluate().isEmpty) continue;
    await tester.tap(done.last);
    await tester.pumpAndSettle();
    return;
  }
  throw StateError('Done button not found in the filters sheet');
}

class _FakeDetection implements IgnoreDetectionService {
  const _FakeDetection([this.result = const IgnoreDetectionResult.empty()]);

  final IgnoreDetectionResult result;

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async => result;

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      result;
}

class _FixedConnections implements ConnectionService {
  _FixedConnections(this.connections);

  final List<Connection> connections;

  @override
  Future<List<Connection>> getAllConnections() async => connections;

  @override
  Future<Connection?> getConnection(String id) async {
    for (final connection in connections) {
      if (connection.id == id) return connection;
    }
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _editConnection = Connection(
  id: 'connection-1',
  provider: 's3',
  displayName: 'Cloudflare R2',
  rcloneConfig: '{"type":"s3"}',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

class _UnusedConnections implements ConnectionService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRepositories implements RepositoryConfigService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopMetadata implements FolderSyncMetadataSyncService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<FolderSyncMetadataSyncResult> sync() async =>
      const FolderSyncMetadataSyncResult(cloudUnavailable: true);
}

class _RecordingRunner extends FolderSyncRunner {
  _RecordingRunner({required super.pairs})
    : super(
        connections: _UnusedConnections(),
        repositories: _UnusedRepositories(),
      );

  @override
  Future<SyncRun> start(
    String pairId, {
    bool dryRun = false,
    String trigger = 'manual',
    bool resync = false,
    String resyncMode = 'newer',
    String? confirmReviewId,
  }) async => SyncRun(
    id: 'run-new',
    pairId: pairId,
    triggerType: trigger,
    mode: fs.SyncMode.copy,
    dryRun: dryRun,
    status: fs.SyncRunStatus.running,
    startedAt: DateTime.now(),
  );

  @override
  Future<void> cancel(String pairId) async {}

  // The capture hosts have no app storage: the card reads the review this
  // run stored in `stats_json` instead of the state dir.
  @override
  Future<SyncEmptySideReview?> loadReview(String pairId) async => null;
}

SyncPair _pair({
  required String id,
  required String name,
  fs.SyncMode mode = fs.SyncMode.twoWay,
  fs.SyncPairStatus status = fs.SyncPairStatus.idle,
  String? repositoryId,
  String sourcePath = '/Users/me/Pictures/Edits',
  String sourceLocalPath = '~/Pictures/Edits',
  String destinationPath = 'workfiles/photo-edits',
  bool rules = true,
}) => SyncPair(
  id: id,
  repositoryId: repositoryId ?? _repository.id,
  name: name,
  sources: [
    SyncEndpoint(kind: 'local', path: sourcePath, localPath: sourceLocalPath),
  ],
  destinations: [
    SyncEndpoint(
      kind: 'remote',
      connectionId: 'connection-1',
      remoteName: 'r2',
      path: destinationPath,
    ),
  ],
  mode: mode,
  status: status,
  trashRetentionDays: 7,
  excludeRules: rules
      ? ExcludeRules(
          entries: const [
            ExcludeEntry.path('~/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
          followStignore: true,
        )
      : const ExcludeRules.empty(),
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

/// Today at 09:41, the time every design sample names.
DateTime _finishedAt() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, 9, 41);
}

/// The eight files list behind a count of 312: five for
/// the sheet as it opens, three more for the grown list.
const _emptySideFiles = [
  {'path': 'Edits/IMG_0412.jpg', 'size': 14889779},
  {'path': 'Edits/IMG_0455.jpg', 'size': 13421773},
  {'path': 'Edits/IMG_0461.jpg', 'size': 16882074},
  {'path': 'Edits/IMG_0470.jpg', 'size': 12163482},
  {'path': 'Edits/IMG_0482.jpg', 'size': 16043213},
  {'path': 'Edits/IMG_0494.jpg', 'size': 14365491},
  {'path': 'Edits/IMG_0501.jpg', 'size': 16672768},
  {'path': 'Edits/IMG_0517.jpg', 'size': 12792627},
];

/// The review block a stopped run stores in `sync_runs.stats_json`
/// (contract section 9): exact count, capped list.
Map<String, Object?> _emptySideReview({
  String kind = 'delete',
  String side = 'source',
  String name = 'Edits',
  int count = 312,
}) => {
  'id': '7f3c9a11b2d4e5f6',
  'kind': kind,
  'side': side,
  'path': side == 'source' ? '/Users/me/Pictures/Edits' : 'workfiles/Backup',
  'name': name,
  'files': _emptySideFiles,
  'count': count,
  'bytes': 4096000,
};

/// Creates only the pairs (and their runs) a scene shows, so the captured
/// screen holds exactly the rows the design draws.
Future<void> _seed(AppDatabase database, Iterable<String> only) async {
  final wanted = only.toSet();
  final pairs = SyncPairService(database);
  final finished = _finishedAt();
  final started = finished.subtract(const Duration(minutes: 1));

  Future<void> put(SyncPair pair, [List<SyncRun> runs = const []]) async {
    if (!wanted.contains(pair.id)) return;
    await pairs.save(pair);
    for (final run in runs) {
      await pairs.saveRun(run);
    }
  }

  // Saved first, so the stopped pair leads the list like the design.
  await put(
    _pair(
      id: 'pair-list',
      name: 'Documents mirror',
      mode: fs.SyncMode.copy,
      status: fs.SyncPairStatus.error,
      sourcePath: '/Users/me/Documents',
      sourceLocalPath: '~/Documents',
      destinationPath: 'workfiles/documents',
    ),
    [
      SyncRun(
        id: 'run-list',
        pairId: 'pair-list',
        triggerType: 'scheduled',
        mode: fs.SyncMode.copy,
        status: fs.SyncRunStatus.failed,
        startedAt: started,
        finishedAt: finished,
        errorMessage:
            'SOURCE_UNREADABLE: source folder cannot be read: '
            '/Users/me/Documents (permission)',
      ),
    ],
  );

  await put(
    _pair(
      id: 'pair-read',
      name: 'Photo edits',
      status: fs.SyncPairStatus.error,
    ),
    [
      SyncRun(
        id: 'run-read',
        pairId: 'pair-read',
        triggerType: 'scheduled',
        mode: fs.SyncMode.twoWay,
        status: fs.SyncRunStatus.failed,
        startedAt: started,
        finishedAt: finished,
        errorMessage:
            'SOURCE_UNREADABLE: source folder cannot be read: '
            '/Users/me/Pictures/Edits (permission)',
      ),
    ],
  );

  await put(
    _pair(
      id: 'pair-write',
      name: 'Photo edits',
      status: fs.SyncPairStatus.error,
      destinationPath: 'workfiles/Backup',
    ),
    [
      SyncRun(
        id: 'run-write',
        pairId: 'pair-write',
        triggerType: 'scheduled',
        mode: fs.SyncMode.twoWay,
        status: fs.SyncRunStatus.failed,
        startedAt: started,
        finishedAt: finished,
        errorMessage:
            'DEST_PERMISSION_DENIED: destination folder cannot be written: '
            'workfiles/Backup',
      ),
    ],
  );

  await put(_pair(id: 'pair-skipped', name: 'Photo edits'), [
    SyncRun(
      id: 'run-skipped',
      pairId: 'pair-skipped',
      triggerType: 'scheduled',
      mode: fs.SyncMode.twoWay,
      status: fs.SyncRunStatus.success,
      startedAt: started,
      finishedAt: finished,
      statsJson: jsonEncode({
        'filesDone': 1240,
        'bytesDone': 412000000,
        'skipped_count': 3,
        'skipped': [
          {
            'path': '/Users/me/Pictures/Edits/Mail/Outlook.pst',
            'reason': 'in_use',
          },
          {
            'path': '/Users/me/Pictures/Edits/HR/salaries.xlsx',
            'reason': 'permission',
          },
          {'path': '/Users/me/Pictures/Edits/draft.docx', 'reason': 'missing'},
        ],
      }),
    ),
    // Older than run-list, so Sync activity lists the stopped run first, the
    // way the design draws it.
    SyncRun(
      id: 'run-list-skipped',
      pairId: 'pair-skipped',
      triggerType: 'scheduled',
      mode: fs.SyncMode.twoWay,
      status: fs.SyncRunStatus.success,
      startedAt: started.subtract(const Duration(minutes: 10)),
      finishedAt: started.subtract(const Duration(minutes: 9)),
      statsJson: jsonEncode({
        'filesDone': 1240,
        'bytesDone': 412000000,
        'skipped_count': 3,
        'skipped': [
          {'path': '/Users/me/Pictures/Edits/draft.docx', 'reason': 'missing'},
        ],
      }),
    ),
  ]);

  await put(_pair(id: 'pair-combined', name: 'Photo edits'), [
    SyncRun(
      id: 'run-combined',
      pairId: 'pair-combined',
      triggerType: 'scheduled',
      mode: fs.SyncMode.twoWay,
      status: fs.SyncRunStatus.success,
      startedAt: started,
      finishedAt: finished,
      statsJson: jsonEncode({
        'filesDone': 1240,
        'bytesDone': 412000000,
        'skipped_count': 3,
        'skipped': [
          {
            'path': '/Users/me/Pictures/Edits/Mail/Outlook.pst',
            'reason': 'in_use',
          },
          {
            'path': '/Users/me/Pictures/Edits/HR/salaries.xlsx',
            'reason': 'permission',
          },
          {'path': '/Users/me/Pictures/Edits/draft.docx', 'reason': 'missing'},
        ],
        'ignore_problems_count': 3,
        'ignore_problems': [
          {
            'file': '/Users/me/Pictures/Edits/.gitignore',
            'kind': 'invalid_line',
            'line': 3,
          },
          {'file': '/Users/me/Pictures/Edits/.stignore', 'kind': 'unreadable'},
          {
            'file': '/Users/me/Pictures/Edits/sub/.stignore',
            'kind': 'include_cycle',
            'include': 'shared.ignore',
          },
        ],
      }),
    ),
  ]);

  // Design "Ignore-file problem": a run that only hit ignore-file
  // problems, with no skipped files.
  await put(_pair(id: 'pair-warn', name: 'Photo edits'), [
    SyncRun(
      id: 'run-warn',
      pairId: 'pair-warn',
      triggerType: 'scheduled',
      mode: fs.SyncMode.twoWay,
      status: fs.SyncRunStatus.success,
      startedAt: started,
      finishedAt: finished,
      statsJson: jsonEncode({
        'filesDone': 1240,
        'bytesDone': 412000000,
        'ignore_problems_count': 3,
        'ignore_problems': [
          {
            'file': '$_home/Pictures/Edits/.gitignore',
            'kind': 'invalid_line',
            'line': 3,
          },
          {'file': '$_home/Pictures/Edits/.stignore', 'kind': 'unreadable'},
          {
            'file': '$_home/Pictures/Edits/sub/.stignore',
            'kind': 'include_cycle',
            'include': 'shared.ignore',
          },
        ],
      }),
    ),
  ]);

  await put(_pair(id: 'pair-clean', name: 'Photo edits'), [
    SyncRun(
      id: 'run-clean',
      pairId: 'pair-clean',
      triggerType: 'scheduled',
      mode: fs.SyncMode.twoWay,
      status: fs.SyncRunStatus.success,
      startedAt: started,
      finishedAt: finished,
      statsJson: jsonEncode({'filesDone': 1240, 'bytesDone': 412000000}),
    ),
  ]);

  await put(_pair(id: 'pair-other', name: 'Photo edits'));

  // The empty-side stop (delete case), the copy case with
  // an empty destination, the run waiting through its three tries, and the
  // plain pair the designs list second.
  await put(
    _pair(
      id: 'pair-empty',
      name: 'Photo edits',
      status: fs.SyncPairStatus.error,
    ),
    [
      SyncRun(
        id: 'run-empty',
        pairId: 'pair-empty',
        triggerType: 'scheduled',
        mode: fs.SyncMode.twoWay,
        status: fs.SyncRunStatus.failed,
        startedAt: started,
        finishedAt: finished,
        errorMessage:
            'SOURCE_EMPTY: source folder is empty; nothing was changed',
        statsJson: jsonEncode({'review': _emptySideReview()}),
      ),
    ],
  );
  await put(
    _pair(
      id: 'pair-copy-empty',
      name: 'Photo edits',
      mode: fs.SyncMode.mirror,
      status: fs.SyncPairStatus.error,
      destinationPath: 'workfiles/Backup',
    ),
    [
      SyncRun(
        id: 'run-copy-empty',
        pairId: 'pair-copy-empty',
        triggerType: 'scheduled',
        mode: fs.SyncMode.mirror,
        status: fs.SyncRunStatus.failed,
        startedAt: started,
        finishedAt: finished,
        errorMessage:
            'SOURCE_EMPTY: source folder is empty; nothing was changed',
        statsJson: jsonEncode({
          'review': _emptySideReview(
            kind: 'copy',
            side: 'destination',
            name: 'Backup',
          ),
        }),
      ),
    ],
  );
  await put(
    _pair(
      id: 'pair-waiting',
      name: 'Photo edits',
      mode: fs.SyncMode.mirror,
      status: fs.SyncPairStatus.syncing,
      destinationPath: 'workfiles/Backup',
    ),
    [
      SyncRun(
        id: 'run-waiting',
        pairId: 'pair-waiting',
        triggerType: 'scheduled',
        mode: fs.SyncMode.mirror,
        status: fs.SyncRunStatus.running,
        startedAt: started,
        heartbeatAt: finished,
        statsJson: jsonEncode({
          'waiting': {
            'side': 'destination',
            'path': 'workfiles/Backup',
            'name': 'Backup',
            'try': 2,
            'tries': 3,
            'next_check_at': '2026-12-17T10:00:00Z',
          },
        }),
      ),
    ],
  );
  await put(
    _pair(
      id: 'pair-docs-ok',
      name: 'Documents mirror',
      mode: fs.SyncMode.copy,
      sourcePath: '$_home/Documents',
      sourceLocalPath: '~/Documents',
      destinationPath: 'workfiles/documents',
    ),
  );

  // The "scrolled to the end" states show this backup's own
  // folder sync pairs, so they carry the phone backup's repository id.
  await put(
    _pair(
      id: 'pair-phone-docs',
      name: 'Documents mirror',
      mode: fs.SyncMode.copy,
      repositoryId: 'repo-phone',
      sourcePath: '$_home/Documents',
      sourceLocalPath: '~/Documents',
      destinationPath: 'workfiles/documents',
    ),
  );
  await put(
    _pair(
      id: 'pair-phone-edits',
      name: 'Photo edits',
      repositoryId: 'repo-phone',
    ),
  );

  // The sidebar's two pairs (same copy, the desktop repository).
  await put(
    _pair(
      id: 'pair-desktop-docs',
      name: 'Documents mirror',
      mode: fs.SyncMode.copy,
      repositoryId: 'repo-desktop',
      sourcePath: '$_home/Documents',
      sourceLocalPath: '~/Documents',
      destinationPath: 'workfiles/documents',
    ),
  );
  await put(
    _pair(
      id: 'pair-desktop-edits',
      name: 'Photo edits',
      repositoryId: 'repo-desktop',
    ),
  );
}

/// The four rows the design draws: the two folder-sync runs as
/// the runner shapes them, then two plain sync_jobs rows.
Future<List<SyncJob>> _syncActivityRows(AppDatabase database) async {
  final runs = await SyncPairService(database).recentRuns(limit: 10);
  final rows = <SyncJob>[];

  for (final run in runs) {
    if (run.id != 'run-list' && run.id != 'run-list-skipped') continue;
    final row = await (database.select(
      database.syncPairs,
    )..where((t) => t.id.equals(run.pairId))).getSingle();
    rows.add(folderSyncRunJob(run: run, pair: row));
  }
  rows.addAll(_plainSyncJobs());
  return rows;
}

/// The two plain `sync_jobs` rows every design lists under the
/// folder-sync rows.
List<SyncJob> _plainSyncJobs() => [
  SyncJob(
    id: 'job-1',
    repositoryId: _repository.id,
    syncMode: SyncMode.oneWay,
    triggerType: 'scheduled',
    status: SyncJobStatus.done,
    startedAt: DateTime(2026, 12, 16, 8, 0),
    finishedAt: DateTime(2026, 12, 16, 8, 0, 42),
    createdAt: DateTime(2026, 12, 16, 8, 0),
  ),
  SyncJob(
    id: 'job-2',
    repositoryId: _repository.id,
    syncMode: SyncMode.oneWay,
    triggerType: 'onAppOpen',
    status: SyncJobStatus.failed,
    startedAt: DateTime(2026, 12, 16, 7, 0),
    finishedAt: DateTime(2026, 12, 16, 7, 0, 3),
    createdAt: DateTime(2026, 12, 16, 7, 0),
  ),
];

/// The "Waiting & empty side" column: the waiting run, the
/// empty-side stop, then the two plain jobs.
Future<List<SyncJob>> _emptySideActivityRows(AppDatabase database) async {
  final service = SyncPairService(database);
  final rows = <SyncJob>[];
  for (final run in await service.recentRuns(limit: 20)) {
    if (run.id != 'run-waiting' && run.id != 'run-empty') continue;
    final row = await (database.select(
      database.syncPairs,
    )..where((t) => t.id.equals(run.pairId))).getSingle();
    rows.add(folderSyncRunJob(run: run, pair: row));
  }
  // Waiting first, the way the design lists them.
  rows.sort((a, b) {
    final aWaiting = a.waitingDetail == null ? 1 : 0;
    final bWaiting = b.waitingDetail == null ? 1 : 0;
    return aWaiting.compareTo(bWaiting);
  });
  rows.addAll(_plainSyncJobs());
  return rows;
}

/// The generic SYNC ACTIVITY rows the desktop sidebars draw (the design's sync rows).
List<SyncJob> _sidebarActivityRows() {
  final base = DateTime(2026, 12, 16, 9, 0);
  return [
    SyncJob(
      id: 'sb-1',
      repositoryId: _repository.id,
      syncMode: SyncMode.twoWay,
      triggerType: 'onFileChange',
      status: SyncJobStatus.active,
      progress: 0.62,
      startedAt: base,
      createdAt: base,
    ),
    SyncJob(
      id: 'sb-2',
      repositoryId: _repository.id,
      syncMode: SyncMode.oneWay,
      triggerType: 'scheduled',
      status: SyncJobStatus.done,
      startedAt: base,
      finishedAt: base.add(const Duration(seconds: 42)),
      createdAt: base,
    ),
    SyncJob(
      id: 'sb-3',
      repositoryId: _repository.id,
      syncMode: SyncMode.backup,
      triggerType: 'manual',
      status: SyncJobStatus.done,
      startedAt: base.subtract(const Duration(minutes: 1)),
      finishedAt: base
          .subtract(const Duration(minutes: 1))
          .add(const Duration(seconds: 18)),
      createdAt: base.subtract(const Duration(minutes: 1)),
    ),
    SyncJob(
      id: 'sb-4',
      repositoryId: _repository.id,
      syncMode: SyncMode.oneWay,
      triggerType: 'onAppOpen',
      status: SyncJobStatus.failed,
      startedAt: base.subtract(const Duration(minutes: 2)),
      finishedAt: base
          .subtract(const Duration(minutes: 2))
          .add(const Duration(seconds: 3)),
      createdAt: base.subtract(const Duration(minutes: 2)),
    ),
  ];
}

/// The design's empty sync rows: this pair's waiting and empty-side rows, then the
/// two plain jobs the sidebar always lists.
List<SyncJob> _sidebarEmptyActivityRows() {
  final base = DateTime(2026, 12, 16, 9, 0);
  final generic = _sidebarActivityRows();
  return [
    SyncJob(
      id: 'sb-wait',
      repositoryId: _repository.id,
      syncMode: SyncMode.twoWay,
      modeLabel: 'Mirror',
      triggerType: 'scheduled',
      status: SyncJobStatus.active,
      startedAt: base,
      createdAt: base,
      waitingDetail: 'Waiting for “Backup” · try 2 of 3',
    ),
    SyncJob(
      id: 'sb-empty',
      repositoryId: _repository.id,
      syncMode: SyncMode.twoWay,
      modeLabel: 'Two-way',
      triggerType: 'scheduled',
      status: SyncJobStatus.failed,
      startedAt: base,
      finishedAt: base,
      createdAt: base,
      emptySideDetail: 'Sync stopped · “Edits” is empty',
    ),
    generic[1],
    generic[3],
  ];
}

/// The "Backup results" rows the activity design draws, with the
/// empty-side stop as its fourth row.
List<activity.ActivityFeedItem> _perm2ActivityItems() {
  const startedAt = 1797442800000;
  return [
    activity.ActivityFeedItem(
      id: 'p2-skipped',
      kind: activity.ActivityKind.backup,
      title: 'Backed up, 3 files skipped',
      detail: 'Work files',
      time: DateTime(2026, 12, 16, 9, 41),
      subtitle: 'Work files · Today, 09:41',
      role: ToneRole.amber,
      icon: 'file-warning',
      skippedCount: 3,
      skipped: [
        BackupPathIssue(
          path: '/Users/me/Documents/draft.docx',
          reason: 'missing',
        ),
      ],
    ),
    activity.ActivityFeedItem(
      id: 'p2-stopped',
      kind: activity.ActivityKind.backup,
      title: 'Backup stopped',
      detail: 'Work files',
      time: DateTime(2026, 12, 16, 9, 40),
      subtitle: "Work files · A folder can't be read",
      role: ToneRole.rose,
      icon: 'triangle-alert',
      bad: true,
    ),
    activity.ActivityFeedItem(
      id: 'p2-empty',
      kind: activity.ActivityKind.backup,
      title: 'Nothing saved',
      detail: 'Photos',
      time: DateTime(2026, 12, 16, 9, 39),
      subtitle: 'Photos · This folder has no files',
      role: ToneRole.amber,
      icon: 'folder',
    ),
    activity.folderRunActivityItem(
      id: 'run-empty',
      pairId: 'pair-empty',
      status: 'failed',
      startedAt: startedAt,
      finishedAt: startedAt + 60000,
      errorMessage: 'SOURCE_EMPTY: source folder is empty; nothing was changed',
      pairName: 'Photo edits',
      sourceFolder: 'Edits',
      destinationFolder: 'photo-edits',
      emptySideFolder: 'Edits',
      stats: activity.folderRunStats(
        jsonEncode({'review': _emptySideReview()}),
      ),
    ),
    activity.ActivityFeedItem(
      id: 'p2-ok',
      kind: activity.ActivityKind.backup,
      title: 'Backup succeeded',
      detail: 'iPhone',
      time: DateTime(2026, 12, 15, 10, 0),
      subtitle: 'iPhone · Yesterday',
    ),
  ];
}

/// The history rows the design draws, built with the real
/// mapping so the copy under test is the shipped copy.
List<activity.ActivityFeedItem> _activityRows() {
  const startedAt = 1797442800000;
  return [
    activity.folderRunActivityItem(
      id: 'run-list',
      pairId: 'pair-list',
      status: 'failed',
      startedAt: startedAt,
      finishedAt: startedAt + 60000,
      errorMessage:
          'SOURCE_UNREADABLE: source folder cannot be read: '
          '/Users/me/Documents (permission)',
      pairName: 'Documents mirror',
      sourceFolder: 'Documents',
      destinationFolder: 'documents',
      stats: activity.folderRunStats('{}'),
    ),
    activity.folderRunActivityItem(
      id: 'run-list-skipped',
      pairId: 'pair-skipped',
      status: 'success',
      startedAt: startedAt + 120000,
      finishedAt: startedAt + 180000,
      errorMessage: null,
      pairName: 'Documents mirror',
      stats: activity.folderRunStats(
        jsonEncode({
          'skipped_count': 3,
          'skipped': [
            {'path': '/Users/me/Documents/draft.docx', 'reason': 'missing'},
          ],
        }),
      ),
    ),
    activity.ActivityFeedItem(
      id: 'backup-1',
      kind: activity.ActivityKind.backup,
      title: 'Backup succeeded',
      detail: 'Scheduled',
      time: DateTime(2026, 12, 16, 8, 0),
      subtitle: 'Scheduled · 3h ago',
    ),
    activity.ActivityFeedItem(
      id: 'sync-1',
      kind: activity.ActivityKind.sync,
      title: 'Sync finished',
      detail: 'Started by you',
      time: DateTime(2026, 12, 16, 7, 0),
      subtitle: 'Started by you · 4h ago',
    ),
    activity.ActivityFeedItem(
      id: 'clean-1',
      kind: activity.ActivityKind.maintenance,
      title: 'Cleanup completed successfully',
      detail: 'Automatic',
      time: DateTime(2026, 12, 15, 10, 0),
      subtitle: 'Automatic · Yesterday',
    ),
    activity.ActivityFeedItem(
      id: 'backup-fail',
      kind: activity.ActivityKind.backup,
      title: 'Backup failed',
      detail: 'After files changed',
      time: DateTime(2026, 12, 12, 9, 0),
      subtitle: 'After files changed · Dec 12',
      bad: true,
    ),
    activity.ActivityFeedItem(
      id: 'recovery-1',
      kind: activity.ActivityKind.recovery,
      title: 'Recovery completed',
      detail: 'Started by you',
      time: DateTime(2026, 12, 8, 9, 0),
      subtitle: 'Started by you · Dec 8',
    ),
  ];
}

/// The three history rows the sidebar draws.
List<activity.ActivityFeedItem> _desktopFeed() => [
  activity.ActivityFeedItem(
    id: 'd-backup',
    kind: activity.ActivityKind.backup,
    title: 'Backup succeeded',
    detail: 'Scheduled',
    time: DateTime(2026, 12, 16, 8, 0),
    subtitle: 'Scheduled · 3h ago',
  ),
  activity.ActivityFeedItem(
    id: 'd-sync',
    kind: activity.ActivityKind.sync,
    title: 'Sync finished',
    detail: 'Started by you',
    time: DateTime(2026, 12, 16, 7, 0),
    subtitle: 'Started by you · 4h ago',
  ),
  activity.ActivityFeedItem(
    id: 'd-clean',
    kind: activity.ActivityKind.maintenance,
    title: 'Cleanup completed successfully',
    detail: 'Automatic',
    time: DateTime(2026, 12, 15, 10, 0),
    subtitle: 'Automatic · Yesterday',
  ),
];

/// Sidebar: the design's five Activity rows, the desktop feed plus
/// one failed backup and one recovery.
List<activity.ActivityFeedItem> _sidebarFeedRows() => [
  ..._desktopFeed(),
  activity.ActivityFeedItem(
    id: 'd-failed',
    kind: activity.ActivityKind.backup,
    title: 'Backup failed',
    detail: 'After files changed',
    time: DateTime(2026, 12, 12, 9, 0),
    subtitle: 'After files changed · Dec 12',
    bad: true,
  ),
  activity.ActivityFeedItem(
    id: 'd-recovery',
    kind: activity.ActivityKind.recovery,
    title: 'Recovery completed',
    detail: 'Started by you',
    time: DateTime(2026, 12, 8, 9, 0),
    subtitle: 'Started by you · Dec 8',
  ),
];

/// The "Selected version" files list (keeps the first
/// changes; the design draws nine).
DiffResult _desktopDiff() => DiffResult(
  changes: [
    for (final path in const [
      '~/Pictures/IMG_2317.jpg',
      '~/Pictures/IMG_2318.jpg',
      '~/Documents/old-draft.docx',
      '~/Documents/report.docx',
      '~/Pictures/IMG_2290.jpg',
      '~/Movies/clip.mov',
      '~/Desktop/notes.txt',
      '~/Downloads/setup.dmg',
      '~/Music/demo.wav',
    ])
      DiffChange(path: path, modifier: '+'),
  ],
  stats: DiffStats(
    changedFiles: 9,
    added: DiffStat(files: 9),
    removed: DiffStat(),
  ),
);

void _write(String path, List<int> bytes) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}

/// Scrolls the nearest scrollable so [finder] lands at [targetY], the y the
/// design frame draws it at: the frames show the rules section
/// under the pushed header, which the app reaches by scrolling.
Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder,
  double targetY,
) async {
  final delta = tester.getRect(finder).top - targetY;
  final scrollable = tester.state<ScrollableState>(
    find.ancestor(of: finder, matching: find.byType(Scrollable)).first,
  );
  final position = scrollable.position;
  final target = (position.pixels + delta)
      .clamp(position.minScrollExtent, position.maxScrollExtent)
      .toDouble();
  position.jumpTo(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _capture(WidgetTester tester, String name) async {
  final bytes = await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    return image.toByteData(format: ui.ImageByteFormat.png);
  });
  _write('$_captureDir/shots/$name.png', bytes!.buffer.asUint8List());
}

/// A folder with a restic repository's `config` file and `keys` folder, which
/// the create sheet reports as already holding a backup.
Future<Directory> _backupFolder(WidgetTester tester) async {
  final dir = await tester.runAsync(() async {
    final made = await Directory.systemTemp.createTemp('syncter-d45-holds');
    await File('${made.path}/config').writeAsString('{}');
    await Directory('${made.path}/keys').create();
    return made;
  });
  addTearDown(() => dir!.delete(recursive: true));
  return dir!;
}

/// Opens Create backup location from the setup screen and types [folder] in.
/// The folder check reads the disk, so the text change runs in real time.
Future<void> _chooseFolderInCreateSheet(
  WidgetTester tester,
  Directory folder,
) async {
  await tester.tap(find.text('This device'));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(() async {
    await tester.enterText(find.byType(EditableText).first, folder.path);
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pump(const Duration(milliseconds: 400));
}

/// The floating tab bar every phone design draws under the screen content —
/// the tab shell's `_GlassBar`, which the capture cannot reach from here.
/// Positions and styles come straight from it: 358×64 at 16/18 from the
/// frame edges, labels 37 px into the bar, 12.5/16 with the selected tab at
/// 600 in ink.
class _CaptureTabBar extends StatelessWidget {
  const _CaptureTabBar({this.selected = 1});

  static const _icons = ['folder-open', 'hard-drive-upload', 'settings'];
  static const _labels = ['Files', 'Backup', 'Settings'];

  /// The active tab: mark Backup (1), marks Files (0).
  final int selected;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      width: 358,
      height: 64,
      decoration: BoxDecoration(
        color: mono.tab,
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: mono.line),
      ),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++)
            Expanded(
              child: SizedBox(
                height: 64,
                child: Stack(
                  children: [
                    Positioned(
                      top: 2,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Center(
                            child: QuietGlyph(
                              _icons[i],
                              size: 22,
                              color: i == selected ? mono.ink : mono.muted,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 37,
                      left: 0,
                      right: 0,
                      child: Text(
                        _labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 12.5,
                          height: 16 / 12.5,
                          fontWeight: i == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: i == selected ? mono.ink : mono.muted,
                          // The route's inherited style carries a decoration
                          // the designs do not draw.
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A sync account that answers "signed in", so the Share a file form shows
/// instead of the sign-in state.
class _CaptureSync extends SyncClientService {
  _CaptureSync(AppDatabase database) : super(database: database);

  @override
  Future<String?> getAuthToken() async => 'capture-token';
}

/// The sharing service behind the six shares the
/// design lists, in the design's order.
class _CaptureSharingService extends SharingService {
  /// [shareCount] keeps the first shares only: the phone lists four,
  /// Lists all six.
  _CaptureSharingService(AppDatabase database, {int shareCount = 6})
    : _shareCount = shareCount,
      super(_CaptureSync(database));

  final int _shareCount;

  @override
  Future<List<Map<String, dynamic>>> listShares() async =>
      _captureShares.take(_shareCount).toList();
}

/// Shares that never answers: the design's Loading state.
class _PendingListSharingService extends SharingService {
  _PendingListSharingService(AppDatabase database)
    : super(_CaptureSync(database));

  @override
  Future<List<Map<String, dynamic>>> listShares() =>
      Completer<List<Map<String, dynamic>>>().future;
}

/// Shares that fails to load: the design's Load error state.
class _FailingListSharingService extends SharingService {
  _FailingListSharingService(AppDatabase database)
    : super(_CaptureSync(database));

  @override
  Future<List<Map<String, dynamic>>> listShares() async =>
      throw Exception('offline');
}

const _captureShares = <Map<String, dynamic>>[
  {
    'id': 'share-1',
    'file_path': 'Photos/2026/IMG_2041.HEIC',
    'kind': 'public',
    'revoked_at': null,
    'owner': true,
    'ready': true,
  },
  {
    'id': 'share-2',
    'file_path': 'Taxes 2025.pdf',
    'kind': 'public',
    'revoked_at': null,
    'owner': true,
    'ready': true,
  },
  {
    'id': 'share-3',
    'file_path': 'Projects.zip',
    'kind': 'account',
    'revoked_at': null,
    'owner': false,
    'ready': true,
    'wrapped_key': '{"sender":"sender-key"}',
  },
  {
    'id': 'share-4',
    'file_path': 'Q4 budget.xlsx',
    'kind': 'account',
    'revoked_at': null,
    'owner': false,
    'ready': true,
    'wrapped_key': '{"sender":"sender-key"}',
  },
  {
    'id': 'share-5',
    'file_path': 'Home video.mp4',
    'kind': 'public',
    'revoked_at': null,
    'owner': true,
    'ready': true,
  },
  {
    'id': 'share-6',
    'file_path': 'Invoices 2026.pdf',
    'kind': 'account',
    'revoked_at': null,
    'owner': false,
    'ready': true,
    'wrapped_key': '{"sender":"sender-key"}',
  },
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  if (_captureDir.isEmpty) {
    test('capture test needs --dart-define=P6_CAPTURE_DIR', () {
      // A normal `flutter test` run writes nothing and only checks the
      // scenes below still pump; run the capture with the dart-define above.
    });
    return;
  }

  final databases = <AppDatabase>[];

  tearDown(() async {
    for (final database in databases) {
      await database.close();
    }
    databases.clear();
  });

  Future<void> runScene(
    WidgetTester tester, {
    required String name,
    required Size size,
    required double topPadding,
    required Brightness brightness,
    required Widget Function() screen,
    Future<void> Function(WidgetTester tester)? beforeCapture,
    required Iterable<String> seedIds,
    bool syncActivity = false,
    bool syncActivityEmpty = false,
    bool sidebarActivity = false,
    bool sidebarEmptyActivity = false,
    bool activityFeed = false,
    List<activity.ActivityFeedItem>? feedItems,
    RepositoryConfig? feedRepository,
    bool deviceInsets = false,
    int tabSelected = 1,
    List<Override> extraOverrides = const [],
  }) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    databases.add(database);
    // The drift test database answers on a real isolate: only runAsync lets
    // those futures complete inside a widget test.
    await tester.runAsync(() => _seed(database, seedIds));
    final pairs = SyncPairService(database);
    final runner = _RecordingRunner(pairs: pairs);
    final syncActivityRows =
        ((syncActivity || syncActivityEmpty)
            ? await tester.runAsync(
                () => syncActivityEmpty
                    ? _emptySideActivityRows(database)
                    : _syncActivityRows(database),
              )
            : null) ??
        const <SyncJob>[];
    final overrides = <Override>[
      appDatabaseProvider.overrideWithValue(database),
      syncPairServiceProvider.overrideWithValue(pairs),
      folderSyncRunnerProvider.overrideWithValue(runner),
      folderSyncSchedulerProvider.overrideWithValue(
        FolderSyncScheduler(pairs: pairs, runner: runner),
      ),
      folderSyncMetadataSyncServiceProvider.overrideWithValue(_NoopMetadata()),
      if (syncActivity || syncActivityEmpty)
        syncJobHistoryProvider.overrideWith((ref) => syncActivityRows),
      if (sidebarActivity)
        syncJobHistoryProvider.overrideWith((ref) => _sidebarActivityRows()),
      // Design "waiting": its sidebar lists this pair's waiting and
      // empty-side rows instead of the generic four.
      if (sidebarEmptyActivity)
        syncJobHistoryProvider.overrideWith(
          (ref) => _sidebarEmptyActivityRows(),
        ),
      if (activityFeed || feedItems != null)
        activity
            .activityFeedProvider(feedRepository ?? _repository)
            .overrideWith((ref) async => feedItems ?? _activityRows()),
      ...extraOverrides,
    ];
    setLayoutSurface(tester, size: size, topPadding: topPadding);
    if (deviceInsets) {
      // The Activity screen sits behind the real SafeArea; with a device
      // status bar its header lands on the design's y.
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 18);
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: _captureKey,
        child: ProviderScope(
          overrides: overrides,
          child: MaterialApp(
            // The DEBUG banner would land in the PNG capture: dumpLayout
            // cannot see it (it paints through a CustomPaint).
            debugShowCheckedModeBanner: false,
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: brightness,
            ),
            home: Stack(
              children: [
                screen(),
                // Every phone design draws the floating tab bar over the
                // screen content (the tab shell stays under pushed screens).
                if (size.width < 760)
                  Positioned(
                    left: 16,
                    bottom: 18,
                    child: _CaptureTabBar(selected: tabSelected),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    if (beforeCapture != null) await beforeCapture(tester);
    await dumpLayout(tester, '$_captureDir/viscmp/app-$name.json');
    await _capture(tester, name);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 50));
  }

  for (final theme in [Brightness.dark, Brightness.light]) {
    final suffix = theme == Brightness.dark ? 'dark' : 'light';
    final phone = const Size(390, 844);
    // Window minus the design frame's 72 px rail and 45 px title bar (the
    // design dumps use --origin 72,44), so right- and bottom-anchored pieces
    // line up with the shifted frame.
    final desktop = const Size(1368, 856);

    testWidgets('capture phone $suffix', (tester) async {
      final brightness = theme;
      await runScene(
        tester,
        name: 's26-cant-read-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-read',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        seedIds: ['pair-read'],
      );
      await runScene(
        tester,
        name: 's26-cant-write-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-write',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-write'],
      );
      await runScene(
        tester,
        name: 's26-files-skipped-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-skipped', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-skipped'],
      );
      await runScene(
        tester,
        name: 's26-skipped-warnings-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-combined', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-combined'],
      );
      await runScene(
        tester,
        name: 's26-files-skipped-list-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-skipped', name: 'Photo edits'),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('3 files skipped · View'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-skipped'],
      );
      // The empty-side stop, the wait through the tries,
      // the copy case and the two review sheets on top of them.
      await runScene(
        tester,
        name: 's26-empty-side-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-empty',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        seedIds: ['pair-empty'],
      );
      await runScene(
        tester,
        name: 's26-waiting-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-waiting',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.syncing,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-waiting'],
      );
      await runScene(
        tester,
        name: 's26-copy-stopped-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-copy-empty',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-copy-empty'],
      );
      await runScene(
        tester,
        name: 'review-delete-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-empty',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('REVIEW'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-empty'],
      );
      await runScene(
        tester,
        name: 'd62-copy-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-copy-empty',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('REVIEW'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-copy-empty'],
      );
      await runScene(
        tester,
        name: 'd62-copy-list-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-copy-empty',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('REVIEW'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Show all 312 files'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-copy-empty'],
      );
      await runScene(
        tester,
        name: 's25-empty-side-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-empty', 'pair-docs-ok'],
      );
      await runScene(
        tester,
        name: 's25-waiting-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-waiting', 'pair-docs-ok'],
      );
      await runScene(
        tester,
        name: 's29-waiting-empty-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SyncSettingsScreen(),
        syncActivityEmpty: true,
        seedIds: ['pair-empty', 'pair-waiting'],
      );
      await runScene(
        tester,
        name: 'perm2-empty-side-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const activity.ActivityScreen(repository: _repository),
        feedItems: _perm2ActivityItems(),
        seedIds: ['pair-empty'],
        deviceInsets: true,
      );
      await runScene(
        tester,
        name: 's25-stopped-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-list', 'pair-other'],
      );
      await runScene(
        tester,
        name: 's29-stopped-skipped-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SyncSettingsScreen(),
        syncActivity: true,
        seedIds: ['pair-list', 'pair-skipped'],
      );
      await runScene(
        tester,
        name: 's23-sync-stopped-skipped-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const activity.ActivityScreen(repository: _repository),
        activityFeed: true,
        seedIds: [],
        deviceInsets: true,
      );
      // Draw an OS notification the app cannot render; the
      // pair shows the screen underneath with the notification copy in the
      // unit tests.
      await runScene(
        tester,
        name: 'perm2-sync-notification-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-skipped', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-clean'],
      );
      await runScene(
        tester,
        name: 's26-warn-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-warn', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-warn'],
      );
      await runScene(
        tester,
        name: 's17-detail-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(_phoneRepository),
      );
      await runScene(
        tester,
        name: 's17-no-rules-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () =>
            RepositoryDetailScreen(repository: _phoneRepositoryNoRules),
        seedIds: [],
        extraOverrides: _dashboardOverrides(_phoneRepositoryNoRules),
      );
      await runScene(
        tester,
        name: 's17-filters-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(_phoneRepository),
        beforeCapture: (tester) => _openFilters(tester),
      );
      await runScene(
        tester,
        name: 's17-filtered-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(_phoneRepository),
        beforeCapture: (tester) => _pickHostAndTag(tester, host: 'iPhone'),
      );
      await runScene(
        tester,
        name: 's17-running-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: [
          // The running design draws three version groups above the fold.
          ..._dashboardOverrides(
            _phoneRepository,
            snapshots: _phoneSnapshots(limit: 3),
          ),
          backupQueueControllerProvider.overrideWith(
            () => _FixedQueue(_runningQueue(_phoneRepository)),
          ),
          waitingCleanupsProvider.overrideWith(
            () => _FixedWaitingCleanups([_waitingCleanupFor(_phoneRepository)]),
          ),
        ],
      );
      await runScene(
        tester,
        name: 's17-end-with-pairs-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: ['pair-phone-docs', 'pair-phone-edits'],
        // The design's end frame starts at ~/Desktop (groups 3–5 of the list).
        extraOverrides: _dashboardOverrides(
          _phoneRepository,
          snapshots: _phoneSnapshots(skip: 2, limit: 3),
        ),
        beforeCapture: (tester) async {
          // The design's "scrolled to the end" frame lines the
          // Folder sync section up at y 288, with the versions card above it.
          await _scrollTo(tester, find.text('FOLDER SYNC'), 288);
        },
      );
      await runScene(
        tester,
        name: 's17-end-no-pairs-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(
          _phoneRepository,
          snapshots: _phoneSnapshots(skip: 2, limit: 3),
        ),
        beforeCapture: (tester) async {
          await _scrollTo(tester, find.text('FOLDER SYNC'), 288);
        },
      );
      await runScene(
        tester,
        name: 's17-warn-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(
          _phoneRepository,
          latestRun: LatestBackupRun(
            finishedAt: _finishedAt(),
            ignoreProblems: _phoneProblems,
          ),
        ),
      );
      await runScene(
        tester,
        name: 's17-d51-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(_phoneRepository),
        beforeCapture: (tester) async {
          await tester.tap(find.byTooltip('Version actions').first);
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 's17-problems-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _phoneRepository),
        seedIds: [],
        extraOverrides: _dashboardOverrides(
          _phoneRepository,
          latestRun: LatestBackupRun(
            finishedAt: _finishedAt(),
            ignoreProblems: _phoneProblems,
          ),
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('3 ignore-file problems · View'));
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 's18-version-history-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => VersionHistoryScreen(
          repository: _phoneRepository,
          group: _versionGroup(),
        ),
        seedIds: [],
        extraOverrides: [
          repositorySnapshotsProvider(_phoneRepository)
              .overrideWith((ref) async => _versionSnapshots()),
        ],
        beforeCapture: (tester) async {
          // The screen re-reads the snapshots in initState; let the second
          // read land before the dump.
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
      await runScene(
        tester,
        name: 's18-empty-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => VersionHistoryScreen(
          repository: _phoneRepository,
          group: _versionGroup(),
        ),
        seedIds: [],
        extraOverrides: [
          repositorySnapshotsProvider(_phoneRepository)
              .overrideWith((ref) async => const []),
        ],
      );
      await runScene(
        tester,
        name: 's18-loading-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => VersionHistoryScreen(
          repository: _phoneRepository,
          group: _versionGroup(),
        ),
        seedIds: [],
        extraOverrides: [
          repositorySnapshotsProvider(_phoneRepository)
              .overrideWith((ref) => Completer<List<SnapshotSummary>>().future),
        ],
        beforeCapture: (tester) async {
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
      await runScene(
        tester,
        name: 's27-never-sync-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => FolderSyncPairEditScreen(
          repository: _repository,
          pair: _pair(
            id: 'pair-rules',
            name: 'Photo edits',
            sourcePath: '$_home/Pictures/Edits',
            sourceLocalPath: '$_home/Pictures/Edits',
            destinationPath: 'workfiles/photo-edits',
          ),
          focusNeverSync: true,
        ),
        seedIds: ['pair-rules'],
        extraOverrides: [
          connectionServiceProvider.overrideWithValue(
            _FixedConnections([_editConnection]),
          ),
          ignoreDetectionServiceProvider.overrideWithValue(
            const _FakeDetection(
              IgnoreDetectionResult(hasGitignore: true, hasStignore: true),
            ),
          ),
        ],
        beforeCapture: (tester) async {
          // focusNeverSync scrolls in a 300 ms animation after the first
          // frame; then line the section up with the design frame's y.
          await tester.pump(const Duration(milliseconds: 400));
          await _scrollTo(tester, find.text('NEVER SYNC'), 209);
        },
      );
    });

    testWidgets('capture folder holds a backup phone $suffix', (tester) async {
      final folder = await _backupFolder(tester);
      await runScene(
        tester,
        name: 'd45-holds-backup-phone-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: theme,
        screen: () => const SetupScreen(),
        seedIds: const [],
        beforeCapture: (tester) => _chooseFolderInCreateSheet(tester, folder),
      );
    });

    testWidgets('capture folder holds a backup desktop $suffix', (
      tester,
    ) async {
      final folder = await _backupFolder(tester);
      await runScene(
        tester,
        name: 'dk-d45-holds-backup-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: theme,
        screen: () => const SetupScreen(),
        seedIds: const [],
        beforeCapture: (tester) => _chooseFolderInCreateSheet(tester, folder),
      );
    });

    testWidgets('capture desktop $suffix', (tester) async {
      final brightness = theme;
      await runScene(
        tester,
        name: 'dk26-cant-read-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-read',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-read'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-cant-write-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-write',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-write'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-files-skipped-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-skipped', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-skipped'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-skipped-warnings-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-combined', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-combined'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-files-skipped-list-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-skipped', name: 'Photo edits'),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('3 files skipped · View'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-list', 'pair-skipped'],
        sidebarActivity: true,
      );
      // The empty-side states at desktop width: the same states with their side
      // panels.
      await runScene(
        tester,
        name: 'dk26-empty-side-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-empty',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-empty'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-waiting-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-waiting',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.syncing,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-waiting'],
        sidebarEmptyActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-copy-stopped-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-copy-empty',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-copy-empty'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-delete-review-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-empty',
            name: 'Photo edits',
            status: fs.SyncPairStatus.error,
          ),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('REVIEW'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-list', 'pair-empty'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk26-copy-review-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(
            id: 'pair-copy-empty',
            name: 'Photo edits',
            mode: fs.SyncMode.mirror,
            status: fs.SyncPairStatus.error,
            destinationPath: 'workfiles/Backup',
          ),
          repository: _repository,
        ),
        beforeCapture: (tester) async {
          await tester.tap(find.text('REVIEW'));
          await tester.pumpAndSettle();
        },
        seedIds: ['pair-list', 'pair-copy-empty'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk25-empty-side-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-empty', 'pair-docs-ok'],
        sidebarActivity: true,
        feedItems: _sidebarFeedRows(),
      );
      await runScene(
        tester,
        name: 'dk25-waiting-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-waiting', 'pair-docs-ok'],
        sidebarActivity: true,
        feedItems: _sidebarFeedRows(),
      );
      await runScene(
        tester,
        name: 'dk29-waiting-empty-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SyncSettingsScreen(),
        syncActivityEmpty: true,
        seedIds: ['pair-empty', 'pair-waiting'],
      );
      await runScene(
        tester,
        name: 'dk25-stopped-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const FolderSyncScreen(repository: _repository),
        seedIds: ['pair-list', 'pair-other'],
        sidebarActivity: true,
        feedItems: _sidebarFeedRows(),
      );
      await runScene(
        tester,
        name: 'dk29-stopped-skipped-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SyncSettingsScreen(),
        syncActivity: true,
        seedIds: ['pair-list', 'pair-skipped'],
      );
      await runScene(
        tester,
        name: 'dk26-warn-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => FolderSyncPairDetailScreen(
          pair: _pair(id: 'pair-warn', name: 'Photo edits'),
          repository: _repository,
        ),
        seedIds: ['pair-list', 'pair-warn'],
        sidebarActivity: true,
      );
      await runScene(
        tester,
        name: 'dk23-sync-stopped-skipped-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const activity.ActivityScreen(repository: _repository),
        activityFeed: true,
        seedIds: [],
      );
      final desktopOverrides = [
        ..._dashboardOverrides(
          _desktopRepository,
          snapshots: _desktopSnapshots(),
        ),
        snapshotDiffProvider(
          repository: _desktopRepository,
          snapshotId1: 'dsnap-0-1',
          snapshotId2: 'dsnap-0-0',
        ).overrideWith((ref) async => _desktopDiff()),
      ];
      await runScene(
        tester,
        name: 'dk17-detail-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: desktopOverrides,
      );
      await runScene(
        tester,
        name: 'dk17-no-exclude-rules-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () =>
            RepositoryDetailScreen(repository: _desktopRepositoryNoRules),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepositoryNoRules,
        extraOverrides: [
          ..._dashboardOverrides(
            _desktopRepositoryNoRules,
            snapshots: _desktopSnapshots(),
          ),
          snapshotDiffProvider(
            repository: _desktopRepository,
            snapshotId1: 'dsnap-0-1',
            snapshotId2: 'dsnap-0-0',
          ).overrideWith((ref) async => _desktopDiff()),
        ],
      );
      await runScene(
        tester,
        name: 'dk17-filters-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: desktopOverrides,
        beforeCapture: (tester) => _openFilters(tester),
      );
      await runScene(
        tester,
        name: 'dk17-filters-active-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: desktopOverrides,
        beforeCapture: (tester) => _pickHostAndTag(tester, host: 'MacBook Pro'),
      );
      await runScene(
        tester,
        name: 'dk17-running-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: [
          // The running design draws four version groups above the fold.
          ..._dashboardOverrides(
            _desktopRepository,
            snapshots: _desktopSnapshots(limit: 4),
          ),
          backupQueueControllerProvider.overrideWith(
            () => _FixedQueue(_runningQueue(_desktopRepository)),
          ),
          waitingCleanupsProvider.overrideWith(
            () =>
                _FixedWaitingCleanups([_waitingCleanupFor(_desktopRepository)]),
          ),
        ],
      );
      await runScene(
        tester,
        name: 'dk17-ignore-problem-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: [
          ..._dashboardOverrides(
            _desktopRepository,
            snapshots: _desktopSnapshots(),
            latestRun: LatestBackupRun(
              finishedAt: _finishedAt(),
              ignoreProblems: _phoneProblems,
            ),
          ),
          snapshotDiffProvider(
            repository: _desktopRepository,
            snapshotId1: 'dsnap-0-1',
            snapshotId2: 'dsnap-0-0',
          ).overrideWith((ref) async => _desktopDiff()),
        ],
      );
      await runScene(
        tester,
        name: 'dk17-ignore-problems-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: [
          ..._dashboardOverrides(
            _desktopRepository,
            snapshots: _desktopSnapshots(),
            latestRun: LatestBackupRun(
              finishedAt: _finishedAt(),
              ignoreProblems: _phoneProblems,
            ),
          ),
          snapshotDiffProvider(
            repository: _desktopRepository,
            snapshotId1: 'dsnap-0-1',
            snapshotId2: 'dsnap-0-0',
          ).overrideWith((ref) async => _desktopDiff()),
        ],
        beforeCapture: (tester) async {
          await tester.tap(find.text('3 ignore-file problems · View'));
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk17-d51-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => RepositoryDetailScreen(repository: _desktopRepository),
        seedIds: ['pair-desktop-docs', 'pair-desktop-edits'],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: desktopOverrides,
        beforeCapture: (tester) async {
          await tester.tap(find.byTooltip('Version actions').first);
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk18-list-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => VersionHistoryScreen(
          repository: _desktopRepository,
          group: SnapshotGroup.groupSnapshots(
            _versionSnapshots(host: 'MacBook Pro'),
          ).first,
        ),
        seedIds: [],
        feedItems: _desktopFeed(),
        feedRepository: _desktopRepository,
        extraOverrides: [
          repositorySnapshotsProvider(
            _desktopRepository,
          ).overrideWith((ref) async => _versionSnapshots(host: 'MacBook Pro')),
          snapshotDiffProvider(
            repository: _desktopRepository,
            snapshotId1: 'version-1',
            snapshotId2: 'version-0',
          ).overrideWith((ref) async => _desktopDiff()),
        ],
        beforeCapture: (tester) async {
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
      // The damaged private key file on Linux — the
      // Settings banner, its Start over panel, and the two sharing screens.
      final captureDb = AppDatabase.test(NativeDatabase.memory());
      databases.add(captureDb);
      await runScene(
        tester,
        name: 'dk39-keyfile-damaged-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk40-keyfile-damaged-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => ShareFileScreen(initialName: 'IMG_2041.HEIC'),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      // Spacing every Shares and Share a file state shares, with no key
      // file damage: phone and desktop.
      await runScene(
        tester,
        name: 's39-list-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb, shareCount: 4),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 's40-form-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => ShareFileScreen(),
        tabSelected: 0,
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk39-list-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk40-form-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => ShareFileScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      // Shares states without a key file problem.
      await runScene(
        tester,
        name: 's39-empty-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb, shareCount: 0),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 's39-load-error-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _FailingListSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 's39-loading-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _PendingListSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
      await runScene(
        tester,
        name: 's39-field-error-$suffix',
        size: phone,
        topPadding: kBoardStatusBarHeight,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.tap(find.widgetWithText(ToneButton, 'OPEN LINK'));
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk39-empty-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb, shareCount: 0),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk39-load-error-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _FailingListSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pumpAndSettle();
        },
      );
      await runScene(
        tester,
        name: 'dk39-loading-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _PendingListSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.pump(const Duration(milliseconds: 50));
        },
      );
      await runScene(
        tester,
        name: 'dk39-field-error-$suffix',
        size: desktop,
        topPadding: 0,
        brightness: brightness,
        screen: () => const SharesScreen(),
        seedIds: [],
        extraOverrides: [
          sharingServiceProvider.overrideWithValue(
            _CaptureSharingService(captureDb),
          ),
        ],
        beforeCapture: (tester) async {
          await tester.tap(find.widgetWithText(ToneButton, 'OPEN LINK'));
          await tester.pumpAndSettle();
        },
      );
    });
  }
}
