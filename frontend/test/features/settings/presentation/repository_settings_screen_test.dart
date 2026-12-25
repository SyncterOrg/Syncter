import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/platform/user_home.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_row.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/account/application/workspace_admin_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';
import 'package:syncter/src/features/activity/application/job_results.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/activity_ledger_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/data/repository_metadata_cache_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/settings/application/pending_repository_removal_provider.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/data/sync_preferences_service.dart';
import 'package:syncter/src/features/settings/presentation/repository_settings_screen.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart'
    show SyncPolicy;

import '../../../support/layout_dump.dart';
import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
);

const _otherRepository = RepositoryConfig(
  id: 'repo-2',
  name: 'Studio NAS',
  path: '/Volumes/Studio',
);

final _keys = <RepositoryKeyInfo>[
  const RepositoryKeyInfo(
    id: '3f2a9c11-current',
    current: true,
    username: 'user',
    hostname: 'macbook',
  ),
  const RepositoryKeyInfo(
    id: '9c4de20b-secondary',
    current: false,
    username: 'user',
    hostname: 'studio-imac',
  ),
];

class _FakeFfi implements FFIRepository {
  List<RepositoryKeyInfo> keys = [..._keys];
  final removedKeys = <String>[];
  final addedKeys = <_AddedKey>[];
  final repairSnapshotsCalls = <_RepairCall>[];
  final repairIndexReadAll = <bool>[];
  final pruneCalls = <_PruneCall>[];
  final cancelled = <String>[];
  Object? webDavError;
  Completer<int>? unlockCompleter;
  Object? unlockError;
  Completer<Map<String, dynamic>>? checkCompleter;
  Completer<Map<String, dynamic>>? repairCompleter;
  Completer<void>? pruneCompleter;
  Completer<Map<String, dynamic>>? copyCompleter;
  Object? pruneError;
  Future<void> Function()? onCancelOperation;

  @override
  Future<List<RepositoryKeyInfo>> listKeys(String password) async => keys;

  Object? removeKeyError;
  int webDavStarts = 0;
  int webDavStops = 0;
  int copies = 0;

  @override
  Future<void> removeKey({required String backupId, required String id}) async {
    if (removeKeyError case final error?) throw error;
    removedKeys.add(id);
    keys = [
      for (final key in keys)
        if (key.id != id) key,
    ];
  }

  @override
  Future<String> addKey({
    required String backupId,
    required String newPassword,
    String username = '',
    String hostname = '',
  }) async {
    addedKeys.add(
      _AddedKey(password: newPassword, username: username, hostname: hostname),
    );
    return 'a41f8e0c12345678';
  }

  @override
  Future<Map<String, dynamic>> check(
    String password, {
    bool readData = false,
  }) async => checkCompleter?.future ?? {'healthy': true};

  @override
  Future<Map<String, dynamic>> repairSnapshots({
    required String backupId,
    List<String> snapshotIds = const [],
    bool dryRun = true,
    bool forget = false,
    bool confirm = false,
  }) async {
    repairSnapshotsCalls.add(
      _RepairCall(dryRun: dryRun, forget: forget, confirm: confirm),
    );
    final pending = repairCompleter;
    if (pending != null) return pending.future;
    return {
      'results': [
        {'id': 'a'},
      ],
    };
  }

  @override
  Future<void> repairIndex(
    String password, {
    bool readAllPacks = false,
    bool confirm = false,
  }) async => repairIndexReadAll.add(readAllPacks);

  @override
  Future<int> unlockRepository(
    String password, {
    bool removeAll = false,
    bool confirm = false,
  }) async {
    final error = unlockError;
    if (error != null) throw error;
    return unlockCompleter?.future ?? 3;
  }

  @override
  Future<Map<String, dynamic>> startWebDav(String backupId) async {
    if (webDavError != null) throw webDavError!;
    webDavStarts++;
    return {'url': 'http://127.0.0.1:58942/vault', 'token': '7f3a9c'};
  }

  @override
  Future<void> stopWebDav() async => webDavStops++;

  @override
  Future<String> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async => '{"loginToken":"test-token"}';

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {}

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {}

  @override
  Future<void> deleteBackupSettings(
    String backupId, {
    required bool forgetKey,
  }) async {}

  final List<String> connectedBackupIds = [];

  @override
  Future<void> connectBackupKey({
    required String backupId,
    required String password,
    String workspaceId = '',
  }) async {
    connectedBackupIds.add(backupId);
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
  }) async {
    pruneCalls.add(
      _PruneCall(
        dryRun: dryRun,
        repackCacheableOnly: repackCacheableOnly,
        repackUncompressed: repackUncompressed,
      ),
    );
    final error = pruneError;
    if (error != null) throw error;
    await pruneCompleter?.future;
  }

  @override
  Future<Map<String, dynamic>> copySnapshots(
    SnapshotCopyRequest request,
  ) async {
    copies++;
    return copyCompleter?.future ??
        {
          'copied': [1, 2],
          'skipped': [3],
        };
  }

  @override
  Future<Map<String, dynamic>> copyProgress() async => {
    'stats': {
      'snapshots': 12,
      'data_blobs': 3402,
      'tree_blobs': 9,
      'packs_total': 100,
      'packs_copied': 44,
      'skipped': 0,
    },
  };

  @override
  Future<void> cancelCopy() async {}

  @override
  Future<bool> cancelOperation(String kind) async {
    cancelled.add(kind);
    await onCancelOperation?.call();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFacade implements SelectedRepositorySessionFacade {
  _FakeFacade(this.repo);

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

class _FakeConfigs implements RepositoryConfigService {
  _FakeConfigs([List<RepositoryConfig>? initial])
    : repositories = [
        ...(initial ?? const [_repository]),
      ];

  final List<RepositoryConfig> repositories;
  final saved = <RepositoryConfig>[];
  final removed = <String>[];
  final selectedIds = <String>[];
  Object? error;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => [...repositories];

  @override
  Future<RepositoryConfig?> getRepository(String id) async =>
      repositories.where((entry) => entry.id == id).firstOrNull;

  @override
  Future<RepositoryConfig> updateRepository(
    String id,
    RepositoryConfig Function(RepositoryConfig current) change,
  ) async {
    if (error case final error?) throw error;
    final updated = change(repositories.firstWhere((entry) => entry.id == id));
    await addRepository(updated);
    return updated;
  }

  @override
  Future<void> addRepository(RepositoryConfig repo) async {
    saved.add(repo);
    final index = repositories.indexWhere((entry) => entry.id == repo.id);
    if (index >= 0) {
      repositories[index] = repo;
    } else {
      repositories.add(repo);
    }
  }

  @override
  Future<void> removeRepository(String id) async {
    if (error case final error?) throw error;
    removed.add(id);
    repositories.removeWhere((entry) => entry.id == id);
  }

  @override
  Future<void> setSelectedRepositoryId(String? id) async =>
      selectedIds.add(id ?? '');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePreferences implements SyncPreferencesService {
  @override
  Future<SyncPreferences> getSettings() async =>
      SyncPreferences.defaults.copyWith(syncOnConfigurationChange: false);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePolicies implements SyncPolicyService {
  final deleted = <String>[];

  @override
  Future<void> deletePolicy(String repositoryId) async =>
      deleted.add(repositoryId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMetadata implements RepositoryMetadataStore {
  final removed = <String>[];

  @override
  Future<void> removeRepositoryStats(String repositoryId) async =>
      removed.add(repositoryId);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDefaults implements BackupDefaultsService {
  @override
  Future<String> getGlobalCompression() async => 'auto';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnections implements ConnectionService {
  _FakeConnections(this.connections);

  final List<Connection> connections;

  @override
  Future<List<Connection>> getAllConnections() async => connections;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReportedResult {
  const _ReportedResult({
    required this.message,
    required this.sub,
    required this.type,
    required this.icon,
  });

  final String message;
  final String? sub;
  final ToneToastType type;
  final String? icon;
}

class _RecordingJobResults extends JobResults {
  final reported = <_ReportedResult>[];

  List<String> get messages => [for (final result in reported) result.message];

  @override
  int build() => 0;

  @override
  Future<void> report({
    required String message,
    String? sub,
    required ToneToastType type,
    String? icon,
    String? actionLabel,
    VoidCallback? onAction,
  }) async {
    reported.add(
      _ReportedResult(message: message, sub: sub, type: type, icon: icon),
    );
  }
}

class _FakeLedger implements ActivityLedgerService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConditions extends DeviceConditions {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Env {
  _Env({
    List<Connection>? connections,
    List<RepositoryConfig>? repositories,
    _FakePolicies? policies,
    this.workspaceId = '',
    this.approvers = const ['approver@example.test'],
    this.approvalRequired = true,
  }) : connections = _FakeConnections(connections ?? const []),
       configs = _FakeConfigs(repositories),
       policies = policies ?? _FakePolicies();

  /// The workspace of the backup, and what its policy says about restores.
  final String workspaceId;
  final List<String> approvers;
  final bool approvalRequired;

  final ffi = _FakeFfi();
  final _FakeConfigs configs;
  final _FakePolicies policies;
  final _FakeConnections connections;
  final metadata = _FakeMetadata();
  final results = _RecordingJobResults();
  final database = AppDatabase.test(NativeDatabase.memory());
  bool _closed = false;

  late final maintenance = MaintenanceRunner(
    database: database,
    syncPolicyService: policies,
    repositoryConfigService: configs,
    sessions: _FakeFacade(ffi),
    activityLedger: _FakeLedger(),
    conditions: _FakeConditions(),
  );

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await database.close();
  }

  List<Override> get overrides => [
    selectedRepositorySessionFacadeProvider.overrideWithValue(_FakeFacade(ffi)),
    maintenanceRunnerProvider.overrideWithValue(maintenance),
    jobResultsProvider.overrideWith(() => results),
    backupDefaultsServiceProvider.overrideWithValue(_FakeDefaults()),
    repositoryConfigServiceProvider.overrideWithValue(configs),
    syncPreferencesServiceProvider.overrideWithValue(_FakePreferences()),
    syncPolicyServiceProvider.overrideWithValue(policies),
    repositoryMetadataStoreProvider.overrideWithValue(metadata),
    connectionServiceProvider.overrideWithValue(connections),
    backupWorkspaceIdProvider(_repository.id)
        .overrideWith((ref) async => workspaceId),
    engineAccountProvider.overrideWithValue(
      EngineAccount(
        serverUrl: () async => 'https://server.test',
        platform: 'macos',
        call: (export, input) async => {
          'success': true,
          'data': {
            'required': approvalRequired,
            'approvers': [
              for (final email in approvers) {'userId': email, 'email': email},
            ],
          },
        },
      ),
    ),
  ];
}

class _AddedKey {
  const _AddedKey({
    required this.password,
    required this.username,
    required this.hostname,
  });

  final String password;
  final String username;
  final String hostname;
}

class _RepairCall {
  const _RepairCall({
    required this.dryRun,
    required this.forget,
    required this.confirm,
  });

  final bool dryRun;
  final bool forget;
  final bool confirm;
}

class _PruneCall {
  const _PruneCall({
    required this.dryRun,
    required this.repackCacheableOnly,
    required this.repackUncompressed,
  });

  final bool dryRun;
  final bool repackCacheableOnly;
  final bool repackUncompressed;
}

Connection _connection({String config = '{"type":"local","name":"remote"}'}) {
  final now = DateTime(2026);
  return Connection(
    id: 'conn-1',
    provider: 's3',
    displayName: 'Cloudflare R2',
    rcloneConfig: config,
    createdAt: now,
    updatedAt: now,
  );
}

Future<void> _pump(
  WidgetTester tester,
  _Env env, {
  Size size = const Size(390, 844),
  Widget? home,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  addTearDown(env.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: env.overrides,
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home ?? const RepositorySettingsScreen(repository: _repository),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

Future<void> _openSheet(WidgetTester tester, String rowTitle) async {
  final finder = find.text(rowTitle);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapSheetButton(WidgetTester tester, String label) async {
  final finder = find.widgetWithText(ToneButton, label.toUpperCase());
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _expireUndo(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pump();
}

/// The ignore probe only runs for the folders the policy names, so the
/// capture needs a policy with one source path.
class _CapturePolicy extends _FakePolicies {
  @override
  Future<SyncPolicy> getPolicy(String repositoryId) async => SyncPolicy(
    syncSources: ['${userHomeDirectory() ?? '/Users/me'}/Pictures'],
  );
}

/// The ignore-file probe the capture needs: both switches are drawn
/// because the chosen folders hold a `.gitignore` and a `.stignore`.
class _CaptureDetection implements IgnoreDetectionService {
  const _CaptureDetection();

  static const _found = IgnoreDetectionResult(
    hasGitignore: true,
    hasStignore: true,
  );

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async => _found;

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      _found;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });

  // The key store call runs in the background; its answer must not depend on
  // an engine library being there.
  setUp(() => FFIBridge.debugSyncCallOverride = (_, _) => {'success': true});
  tearDown(() => FFIBridge.debugSyncCallOverride = null);

  // Design "Never back up": without --dart-define this writes nothing and
  // only proves the screen pumps, like test/p6_viscmp_capture_test.dart.
  const captureDir = String.fromEnvironment('P6_CAPTURE_DIR');
  if (captureDir.isNotEmpty) {
    const captureKey = Key('p32-capture');

    Future<void> captureNeverBackUp(
      WidgetTester tester, {
      required String name,
      required Size size,
      required double topPadding,
      required double alignY,
      required Brightness brightness,
    }) async {
      final repository = RepositoryConfig(
        id: 'repo-phone',
        name: 'iPhone',
        // Design sample: the subtitle reads the design's path.
        path: '~/Backups/syncter',
        excludeRules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('~/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
          followGitignore: true,
          followStignore: true,
        ),
      );
      final env = _Env(repositories: [repository], policies: _CapturePolicy());
      addTearDown(env.dispose);
      setLayoutSurface(tester, size: size, topPadding: topPadding);
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: ProviderScope(
            overrides: [
              ...env.overrides,
              // ignore: riverpod_lint/scoped_providers_should_specify_dependencies
              ignoreDetectionServiceProvider.overrideWithValue(
                const _CaptureDetection(),
              ),
            ],
            child: MaterialApp(
              navigatorKey: rootNavigatorKey,
              debugShowCheckedModeBanner: false,
              theme: AppThemeBuilder.build(
                preset: AppThemeCatalog.presets.first,
                brightness: brightness,
              ),
              home: RepositorySettingsScreen(
                repository: repository,
                focusNeverBackUp: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // focusNeverBackUp scrolls in a 300 ms animation after the first frame;
      // then line the section up with the design frame's y (209 phone, 132
      // desktop).
      await tester.pump(const Duration(milliseconds: 400));
      final section = find.text('NEVER BACK UP');
      final delta = tester.getRect(section).top - alignY;
      final scrollable = tester.state<ScrollableState>(
        find.ancestor(of: section, matching: find.byType(Scrollable)).first,
      );
      final position = scrollable.position;
      final target = (position.pixels + delta)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      position.jumpTo(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await dumpLayout(tester, '$captureDir/viscmp/app-$name.json');
      final bytes = await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        final image = await boundary.toImage(pixelRatio: 1);
        return image.toByteData(format: ui.ImageByteFormat.png);
      });
      final shot = File('$captureDir/shots/$name.png');
      shot.parent.createSync(recursive: true);
      shot.writeAsBytesSync(bytes!.buffer.asUint8List());
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('capture phone Never back up dark', (tester) async {
      await captureNeverBackUp(
        tester,
        name: 's32-never-back-up-dark',
        size: const Size(390, 844),
        topPadding: kBoardStatusBarHeight,
        alignY: 209,
        brightness: Brightness.dark,
      );
    });

    testWidgets('capture phone Never back up light', (tester) async {
      await captureNeverBackUp(
        tester,
        name: 's32-never-back-up-light',
        size: const Size(390, 844),
        topPadding: kBoardStatusBarHeight,
        alignY: 209,
        brightness: Brightness.light,
      );
    });

    testWidgets('capture desktop Never back up dark', (tester) async {
      await captureNeverBackUp(
        tester,
        name: 'dk32-never-back-up-dark',
        size: const Size(1368, 856),
        topPadding: 0,
        alignY: 132,
        brightness: Brightness.dark,
      );
    });

    testWidgets('capture desktop Never back up light', (tester) async {
      await captureNeverBackUp(
        tester,
        name: 'dk32-never-back-up-light',
        size: const Size(1368, 856),
        topPadding: 0,
        alignY: 132,
        brightness: Brightness.light,
      );
    });
  }
  testWidgets('renders the Screen tone sections and the Sync rules rename', (
    tester,
  ) async {
    await _pump(tester, _Env());

    expect(find.text('MacBook Pro'), findsOneWidget);
    expect(find.text('This device · /Users/me/Backups'), findsOneWidget);
    expect(find.text('BACKUP'), findsOneWidget);
    expect(find.text('KEYS'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Add password key'), findsOneWidget);

    await tester.ensureVisible(find.text('Sync rules'));
    expect(find.text('Sync rules'), findsOneWidget);
    expect(find.text('Sync policy'), findsNothing);
  });

  testWidgets('desktop splits the sections into a side list', (tester) async {
    await _pump(tester, _Env(), size: const Size(1280, 900));

    expect(find.text('This device · /Users/me/Backups'), findsOneWidget);
    expect(find.text('SECTIONS'), findsOneWidget);
    expect(find.text('General'), findsOneWidget);
    expect(find.text('Sharing and sync'), findsOneWidget);
    expect(find.text('Maintenance'), findsOneWidget);
    expect(find.text('Danger zone'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Sync rules'), findsNothing);

    await tester.tap(find.text('Sharing and sync'));
    await tester.pumpAndSettle();
    expect(find.text('Sync rules'), findsOneWidget);
  });

  testWidgets(
    'the narrow backup settings scroll to the last section at 853 by 480',
    (tester) async {
      // The 72 px shell rail sits beside the page; the content gets 709 px.
      await _pump(
        tester,
        _Env(),
        size: const Size(853, 480),
        home: const Row(
          children: [
            SizedBox(width: 72),
            Expanded(child: RepositorySettingsScreen(repository: _repository)),
          ],
        ),
      );

      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text('Remove this backup'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Remove this backup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('removing a key commits after the undo window', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.tap(find.text('Remove'));
    await tester.pump();

    expect(find.text('9c4de20b'), findsNothing);
    expect(find.text('Backup key removed'), findsOneWidget);
    expect(find.text('9c4de20b · user@studio-imac'), findsOneWidget);
    expect(env.ffi.removedKeys, isEmpty);

    await _expireUndo(tester);
    expect(env.ffi.removedKeys, ['9c4de20b-secondary']);
  });

  testWidgets('Undo on a key removal prevents the engine call', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(find.text('BACKUP KEY REMOVED'), findsNothing);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    expect(find.text('9c4de20b'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    expect(env.ffi.removedKeys, isEmpty);
  });

  testWidgets('removing a backup pops first and deletes after expiry', (
    tester,
  ) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();

    expect(find.text('open-settings'), findsOneWidget);
    expect(find.text('Backup removed'), findsOneWidget);
    expect(env.configs.removed, isEmpty);

    await _expireUndo(tester);
    expect(env.configs.removed, ['repo-1']);
    expect(env.policies.deleted, ['repo-1']);
  });

  testWidgets('Undo keeps a removed backup', (tester) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();
    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(env.configs.removed, isEmpty);
  });

  testWidgets('repair review sheet gates Repair until the checkbox', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Repair damaged versions');
    expect(find.text('Dry run'), findsOneWidget);
    expect(find.text('RUN DRY RUN'), findsOneWidget);

    await tester.tap(find.text('Remove original damaged versions'));
    await tester.pump();
    await tester.tap(find.text('Dry run'));
    await tester.pump();
    expect(find.text('I understand originals will be removed'), findsOneWidget);

    await tester.tap(find.text('REPAIR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.ffi.repairSnapshotsCalls, isEmpty);

    await tester.tap(find.text('I understand originals will be removed'));
    await tester.pump();
    await _tapSheetButton(tester, 'Repair');

    expect(env.ffi.repairSnapshotsCalls, hasLength(1));
    expect(env.ffi.repairSnapshotsCalls.single.dryRun, isFalse);
    expect(env.ffi.repairSnapshotsCalls.single.forget, isTrue);
    expect(env.ffi.repairSnapshotsCalls.single.confirm, isTrue);
    expect(env.results.messages, ['Repaired 1 version.']);
  });

  testWidgets('unlock review sheet requires the interrupt acknowledgement', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Unlock backup');
    expect(find.text('Remove all locks'), findsOneWidget);
    expect(find.text('UNLOCK'), findsOneWidget);

    await tester.tap(find.text('Remove all locks'));
    await tester.pump();
    expect(
      find.text('I understand this can interrupt other devices'),
      findsOneWidget,
    );

    await tester.tap(find.text('UNLOCK'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(env.results.messages, isEmpty);

    await tester.tap(
      find.text('I understand this can interrupt other devices'),
    );
    await tester.pump();
    await _tapSheetButton(tester, 'Unlock');

    expect(env.results.messages, ['Removed 3 locks.']);
  });

  testWidgets('copy review sheet validates, then copies', (tester) async {
    final env = _Env(connections: [_connection()]);
    await _pump(tester, env);

    await _openSheet(tester, 'Copy versions to another backup');
    expect(find.text('Copy versions'), findsOneWidget);

    await _tapSheetButton(tester, 'Copy');
    expect(
      find.text('Choose a connection, path and destination password'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField).at(0), 'workfiles-archive');
    await tester.enterText(find.byType(TextField).at(1), 'backups-2026');
    await _tapSheetButton(tester, 'Copy');

    expect(env.results.messages, ['Copied 2 version(s); skipped 1.']);
    // The destination key goes to the engine under an ID, never as a field.
    expect(env.ffi.connectedBackupIds, hasLength(1));
    expect(env.ffi.connectedBackupIds.single, isNot(contains('backups-2026')));
  });

  /// Starts each action that lets the content of a backup out of Syncter.
  Future<void> letOut(WidgetTester tester, String row) async {
    if (row == 'Browse versions over WebDAV') {
      await tester.ensureVisible(find.text(row));
      await tester.pumpAndSettle();
      await tester.tap(find.text(row));
      await tester.pump();
    } else {
      await _openSheet(tester, row);
      final copy = row == 'Copy versions to another backup';
      await tester.enterText(
        find.byType(TextField).at(0),
        copy ? 'archive' : 'backups-2026',
      );
      await tester.enterText(find.byType(TextField).at(1), 'backups-2026');
      await _tapSheetButton(tester, copy ? 'Copy' : 'Add key');
    }
    // Not until it settles: a toast would be gone by then.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  for (final (row, ask) in [
    (
      'Copy versions to another backup',
      'Ask an admin to approve copying these items out.',
    ),
    (
      'Browse versions over WebDAV',
      'Ask an admin to approve a whole-backup restore.',
    ),
    (
      'Add password key',
      'Ask an admin to approve a password that opens the whole backup.',
    ),
  ]) {
    int runs(_Env env) =>
        env.ffi.copies + env.ffi.webDavStarts + env.ffi.addedKeys.length;

    testWidgets('$row of a workspace backup asks for approval', (tester) async {
      final env = _Env(connections: [_connection()], workspaceId: 'ws-1');
      await _pump(tester, env);

      await letOut(tester, row);
      expect(find.byType(RestoreApprovalScreen), findsOneWidget);
      expect(find.text(ask), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(runs(env), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$row stops when nobody can approve', (tester) async {
      final env = _Env(
        connections: [_connection()],
        workspaceId: 'ws-1',
        approvers: const [],
      );
      await _pump(tester, env);

      await letOut(tester, row);
      expect(
        find.textContaining('Nobody can approve restores in this workspace'),
        findsOneWidget,
      );
      expect(runs(env), 0);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('$row runs when the workspace asks no approval', (
      tester,
    ) async {
      final env = _Env(
        connections: [_connection()],
        workspaceId: 'ws-1',
        approvalRequired: false,
      );
      await _pump(tester, env);

      await letOut(tester, row);
      expect(find.byType(RestoreApprovalScreen), findsNothing);
      expect(runs(env), 1);
      await tester.pump(const Duration(seconds: 7));
    });
  }

  testWidgets('clean up review sheet previews and reports on the row', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Clean up');
    expect(find.text('CLEAN UP'), findsOneWidget);
    expect(find.text('5% (default)'), findsOneWidget);
    final cleanup = tester.widget<ToneButton>(
      find.ancestor(
        of: find.text('CLEAN UP'),
        matching: find.byType(ToneButton),
      ),
    );
    expect(cleanup.kind, ToneButtonKind.danger);

    await tester.tap(find.text('Dry run'));
    await tester.pump();
    final preview = tester.widget<ToneButton>(
      find.ancestor(
        of: find.text('PREVIEW CLEANUP'),
        matching: find.byType(ToneButton),
      ),
    );
    expect(preview.kind, ToneButtonKind.primary);
    await _tapSheetButton(tester, 'Preview cleanup');

    expect(env.ffi.pruneCalls, hasLength(1));
    expect(env.ffi.pruneCalls.single.dryRun, isTrue);
    expect(
      find.text('Cleanup preview complete. No data was removed.'),
      findsOneWidget,
    );
    expect(env.results.messages, [
      'Cleanup preview complete. No data was removed.',
    ]);
  });

  testWidgets('compression choice rows are 44 px tall', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Default backup compression');
    final row = find.ancestor(
      of: find.text('Use global default'),
      matching: find.byType(ToneChoiceRow),
    );
    expect(tester.getSize(row).height, 44);
  });

  testWidgets('running maintenance rows have progress semantic labels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final env = _Env();
    await _pump(tester, env);

    env.ffi.checkCompleter = Completer<Map<String, dynamic>>();
    await tester.ensureVisible(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check'));
    await tester.pump();
    expect(find.bySemanticsLabel('Health check progress'), findsOneWidget);
    env.ffi.checkCompleter!.complete({'healthy': true});
    await tester.pump();
    await tester.pump();

    env.ffi.checkCompleter = Completer<Map<String, dynamic>>();
    await tester.ensureVisible(find.text('Deep check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deep check'));
    await tester.pump();
    expect(find.bySemanticsLabel('Deep health check progress'), findsOneWidget);
    env.ffi.checkCompleter!.complete({'healthy': true});
    await tester.pump();
    await tester.pump();

    env.ffi.pruneCompleter = Completer<void>();
    await _openSheet(tester, 'Clean up');
    await _tapSheetButton(tester, 'Clean up');
    await tester.pump();
    expect(find.bySemanticsLabel('Cleanup progress'), findsOneWidget);
    env.ffi.pruneCompleter!.complete();
    await tester.pump();
    await tester.pump();
    semantics.dispose();
  });

  testWidgets('deep health check starts at once with progress on its row', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.ensureVisible(find.text('Deep check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deep check'));
    await tester.pumpAndSettle();

    expect(find.text('Deep health check?'), findsNothing);
    expect(find.text('Status: healthy'), findsOneWidget);
  });

  testWidgets('Repair index starts at once; Read all data picks the deep '
      'repair', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await tester.ensureVisible(find.text('Repair index'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair index'));
    await tester.pumpAndSettle();
    expect(env.ffi.repairIndexReadAll, [false]);

    await tester.ensureVisible(find.text('Read all data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read all data'));
    await tester.pump();
    await tester.ensureVisible(find.text('Repair index'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repair index'));
    await tester.pumpAndSettle();
    expect(env.ffi.repairIndexReadAll, [false, true]);
  });

  testWidgets('WebDAV stays a row with Open and Stop server', (tester) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Browse versions over WebDAV');
    expect(find.textContaining('127.0.0.1:58942'), findsOneWidget);
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('STOP SERVER'), findsOneWidget);

    await tester.tap(find.text('STOP SERVER'));
    await tester.pumpAndSettle();
    expect(find.text('Server stopped.'), findsOneWidget);
  });

  testWidgets('a running WebDAV server can be stopped after coming back', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env, home: const _RepositoriesStub());
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await _openSheet(tester, 'Browse versions over WebDAV');
    expect(find.text('STOP SERVER'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(env.ffi.webDavStops, 0);
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();

    expect(find.textContaining('127.0.0.1:58942'), findsOneWidget);
    await tester.ensureVisible(find.text('STOP SERVER'));
    await tester.tap(find.text('STOP SERVER'));
    await tester.pumpAndSettle();
    expect(env.ffi.webDavStops, 1);
    expect(find.text('STOP SERVER'), findsNothing);
  });

  testWidgets('rename and compression keep rules that were saved meanwhile', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);
    final rules = ExcludeRules(entries: [ExcludeEntry.pattern('*.tmp')]);
    env.configs.repositories[0] = _repository.copyWith(excludeRules: rules);

    await _openSheet(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'Studio');
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.repositories.single.name, 'Studio');
    expect(env.configs.repositories.single.excludeRules, rules);

    await _openSheet(tester, 'Default backup compression');
    await tester.tap(find.text('Off'));
    await tester.pump();
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.repositories.single.defaultCompression, 'off');
    expect(env.configs.repositories.single.name, 'Studio');
    expect(env.configs.repositories.single.excludeRules, rules);
  });

  testWidgets('a rename that is not saved says so and keeps the old name', (
    tester,
  ) async {
    final env = _Env()..configs.error = StateError('disk full');
    await _pump(tester, env);

    await _openSheet(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'Studio');
    await _tapSheetButton(tester, 'Save');
    expect(find.text('Could not rename the backup'), findsOneWidget);
    expect(find.text('Studio'), findsNothing);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('removals that fail after the page is closed are reported', (
    tester,
  ) async {
    final env = _Env()
      ..configs.error = StateError('disk full')
      ..ffi.removeKeyError = StateError('offline');
    await _pump(tester, env, home: const _RepositoriesStub());
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _expireUndo(tester);
    expect(env.results.messages, ['Could not remove the key']);

    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();
    await _expireUndo(tester);
    expect(env.results.messages.last, 'Could not remove MacBook Pro');
    expect(find.text('repos:MacBook Pro'), findsOneWidget);
  });

  testWidgets('desktop WebDAV row shows Open, Copy and Stop server', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env, size: const Size(1440, 900));

    await tester.tap(find.text('Maintenance'));
    await tester.pumpAndSettle();
    await _openSheet(tester, 'Browse versions over WebDAV');

    expect(find.textContaining('127.0.0.1:58942'), findsOneWidget);
    expect(find.text('OPEN'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('STOP SERVER'), findsOneWidget);
    final stop = tester.widget<ToneButton>(
      find.ancestor(
        of: find.text('STOP SERVER'),
        matching: find.byType(ToneButton),
      ),
    );
    expect(stop.kind, ToneButtonKind.danger);
  });

  testWidgets('rename, password, key and compression are input sheets', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env);

    await _openSheet(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'MacBook Pro 2026');
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.saved.last.name, 'MacBook Pro 2026');

    await _openSheet(tester, 'Add password key');
    await _tapSheetButton(tester, 'Add key');
    expect(find.text('Use at least 8 characters.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'backups-2026');
    await tester.enterText(find.byType(TextField).at(1), 'backups-2026');
    await _tapSheetButton(tester, 'Add key');
    expect(find.text('Added backup key a41f8e0c.'), findsOneWidget);

    await _openSheet(tester, 'Default backup compression');
    expect(find.text('Using global default: Auto'), findsOneWidget);
    await tester.tap(find.text('Off'));
    await tester.pump();
    await _tapSheetButton(tester, 'Save');
    expect(env.configs.saved.last.defaultCompression, 'off');
  });

  testWidgets('unlock running row keeps Cancel and cancels the engine job', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final env = _Env();
    env.ffi.unlockCompleter = Completer<int>();
    await _pump(tester, env);

    await _openSheet(tester, 'Unlock backup');
    await tester.tap(find.text('Remove all locks'));
    await tester.pump();
    await tester.tap(
      find.text('I understand this can interrupt other devices'),
    );
    await tester.pump();
    await _tapSheetButton(tester, 'Unlock');

    expect(find.text('Removing locks…'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.bySemanticsLabel('Cancel unlock'), findsOneWidget);
    expect(find.bySemanticsLabel('Unlock progress'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(env.ffi.cancelled, contains(EngineOperation.unlock));

    env.ffi.unlockCompleter!.complete(3);
    await tester.pump();
    await tester.pump();
    expect(env.results.messages, ['Removed 3 locks.']);
    semantics.dispose();
  });

  testWidgets('a cancelled unlock says so without an error', (tester) async {
    final env = _Env();
    final completer = Completer<int>();
    env.ffi.unlockCompleter = completer;
    env.ffi.onCancelOperation = () async {
      if (!completer.isCompleted) {
        completer.completeError(
          const FfiException('cancelled', code: 'CANCELLED'),
        );
      }
    };
    await _pump(tester, env);

    await _openSheet(tester, 'Unlock backup');
    await _tapSheetButton(tester, 'Unlock');
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(env.results.messages, ['Unlock cancelled.']);
    expect(env.results.reported.single.type, ToneToastType.info);
    expect(find.text('Unlock failed.'), findsNothing);
    expect(find.text('Removing locks…'), findsNothing);
  });

  testWidgets('leaving the screen during a key undo window commits once', (
    tester,
  ) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(env.ffi.removedKeys, isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('open-settings'), findsOneWidget);
    expect(env.ffi.removedKeys, isEmpty);

    await _expireUndo(tester);
    expect(env.ffi.removedKeys, ['9c4de20b-secondary']);
  });

  testWidgets(
    'removing the selected backup hides it everywhere, switches selection and '
    'restores on Undo',
    (tester) async {
      final env = _Env(repositories: [_repository, _otherRepository]);
      await _pump(tester, env, home: const _RepositoriesStub());
      await tester.pumpAndSettle();
      expect(find.text('repos:MacBook Pro, Studio NAS'), findsOneWidget);
      expect(find.text('selected:MacBook Pro'), findsOneWidget);

      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove this backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('repos:Studio NAS'), findsOneWidget);
      expect(find.text('selected:Studio NAS'), findsOneWidget);
      expect(find.text('Backup removed'), findsOneWidget);
      expect(env.configs.removed, isEmpty);

      await tester.tap(find.text('UNDO'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('repos:MacBook Pro, Studio NAS'), findsOneWidget);
      expect(find.text('selected:MacBook Pro'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(env.configs.removed, isEmpty);

      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove this backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove this backup'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('repos:Studio NAS'), findsOneWidget);
      await _expireUndo(tester);
      expect(env.configs.removed, ['repo-1']);
      expect(find.text('repos:Studio NAS'), findsOneWidget);
      expect(find.text('selected:Studio NAS'), findsOneWidget);
    },
  );

  testWidgets('removing the only backup leaves no selected backup', (
    tester,
  ) async {
    final env = _Env();
    await _pump(tester, env, home: const _RepositoriesStub());
    await tester.pumpAndSettle();
    expect(find.text('repos:MacBook Pro'), findsOneWidget);
    expect(find.text('selected:MacBook Pro'), findsOneWidget);

    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Remove this backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove this backup'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('repos:(none)'), findsOneWidget);
    expect(find.text('selected:none'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(_RepositoriesStub)),
      listen: false,
    );
    expect(container.read(pendingRepositoryRemovalProvider), {'repo-1'});
    container.read(pendingRepositoryRemovalProvider.notifier).clear('repo-1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('repos:MacBook Pro'), findsOneWidget);
  });

  testWidgets('a repair result arrives once after leaving Never back up', (
    tester,
  ) async {
    final env = _Env();
    final pending = Completer<Map<String, dynamic>>();
    env.ffi.repairCompleter = pending;
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-settings'));
    await tester.pumpAndSettle();

    await _openSheet(tester, 'Repair damaged versions');
    await _tapSheetButton(tester, 'Run dry run');

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RepositorySettingsScreen), findsNothing);
    expect(env.results.messages, isEmpty);

    pending.complete({
      'results': [
        {'id': 'a'},
        {'id': 'b'},
      ],
      'changed_count': 0,
      'unreadable_count': 0,
    });
    await tester.pump();
    await tester.pump();

    expect(env.results.messages, ['No version needs a repair.']);
    // Nothing is reported a second time.
    await tester.pump(const Duration(seconds: 6));
    expect(env.results.messages, ['No version needs a repair.']);
  });

  for (final (dryRun, changed, unreadable, message, sub, type) in [
    (true, 2, 0, '2 versions can be repaired.', null, ToneToastType.info),
    (false, 0, 0, 'No version needs a repair.', null, ToneToastType.info),
    (
      false,
      2,
      1,
      'Repaired 2 versions.',
      "1 version can't be read, so it can't be repaired.",
      ToneToastType.warning,
    ),
    (
      false,
      0,
      3,
      'No version can be repaired.',
      "3 versions can't be read, so they can't be repaired.",
      ToneToastType.warning,
    ),
  ]) {
    testWidgets('a repair that changes $changed and cannot read $unreadable of '
        '5 versions says so (dry run: $dryRun)', (tester) async {
      final env = _Env();
      env.ffi.repairCompleter = Completer<Map<String, dynamic>>()
        ..complete({
          'results': [
            for (var i = 0; i < 5; i++) {'id': '$i'},
          ],
          'changed_count': changed,
          'unreadable_count': unreadable,
        });
      await _pump(tester, env);

      await _openSheet(tester, 'Repair damaged versions');
      if (!dryRun) {
        await tester.tap(find.text('Dry run'));
        await tester.pump();
      }
      await _tapSheetButton(tester, dryRun ? 'Run dry run' : 'Repair');

      final result = env.results.reported.single;
      expect(result.message, message);
      expect(result.sub, sub);
      expect(result.type, type);
    });
  }

  testWidgets('a cleanup without any version left is no failure', (
    tester,
  ) async {
    final env = _Env();
    env.ffi.pruneError = const FfiException(
      'no version was found, but the backup holds data; nothing was deleted',
      code: 'PRUNE_NO_VERSIONS',
    );
    await _pump(tester, env);

    await _openSheet(tester, 'Clean up');
    await _tapSheetButton(tester, 'Clean up');
    await tester.pump();

    expect(env.results.messages, [
      'No versions are left. The space is freed after the next backup.',
    ]);
    expect(env.results.reported.single.type, ToneToastType.info);
    expect(env.results.reported.single.icon, isNull);
  });

  testWidgets('a running cleanup can be cancelled without removing stats', (
    tester,
  ) async {
    final env = _Env();
    final pending = Completer<void>();
    env.ffi.pruneCompleter = pending;
    env.ffi.onCancelOperation = () async {
      if (!pending.isCompleted) {
        pending.completeError(
          const FfiException('cancelled', code: 'CANCELLED'),
        );
      }
    };
    await _pump(tester, env);

    await _openSheet(tester, 'Clean up');
    await _tapSheetButton(tester, 'Clean up');
    await tester.pump();
    expect(find.text('Cleaning up…'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(env.ffi.cancelled, contains(EngineOperation.prune));
    expect(env.results.messages, [
      'Cleanup cancelled. Unused data stays until the next cleanup.',
    ]);
    expect(env.results.reported.single.type, ToneToastType.info);
    expect(env.metadata.removed, isEmpty);
    expect(find.text('Cleaning up…'), findsNothing);
    expect(
      find.text('Cleanup cancelled. Unused data stays until the next cleanup.'),
      findsOneWidget,
    );
  });

  testWidgets('two maintenance jobs started quickly report once each', (
    tester,
  ) async {
    final env = _Env();
    env.ffi.checkCompleter = Completer<Map<String, dynamic>>();
    env.ffi.pruneCompleter = Completer<void>();
    await _pump(tester, env);

    await tester.ensureVisible(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check'));
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);

    // The health check bar never stops moving, so pump fixed frames.
    await tester.ensureVisible(find.text('Clean up'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Clean up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _tapSheetButton(tester, 'Clean up');
    await tester.pump();
    expect(find.text('Cleaning up…'), findsOneWidget);

    env.ffi.pruneCompleter!.complete();
    env.ffi.checkCompleter!.complete({'healthy': true});
    await tester.pump();
    await tester.pump();

    expect(env.results.messages, hasLength(2));
    expect(
      env.results.messages,
      containsAll(['Cleanup completed successfully', 'Status: healthy']),
    );
    await tester.pump(const Duration(seconds: 6));
    expect(env.results.messages.length, 2);
  });

  testWidgets('unlock, check and cleanup results arrive once after leaving', (
    tester,
  ) async {
    final env = _Env();
    await _pump(
      tester,
      env,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const RepositorySettingsScreen(repository: _repository),
                ),
              ),
              child: const Text('open-settings'),
            ),
          ),
        ),
      ),
    );

    Future<void> open() async {
      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
    }

    Future<void> leave() async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(RepositorySettingsScreen), findsNothing);
    }

    // Unlock.
    env.ffi.unlockCompleter = Completer<int>();
    await open();
    await _openSheet(tester, 'Unlock backup');
    await _tapSheetButton(tester, 'Unlock');
    expect(find.text('Removing locks…'), findsOneWidget);
    await leave();
    env.ffi.unlockCompleter!.complete(2);
    await tester.pump();
    await tester.pump();
    expect(env.results.messages, ['Removed 2 locks.']);

    // Health check.
    env.ffi.checkCompleter = Completer<Map<String, dynamic>>();
    await open();
    await tester.ensureVisible(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check'));
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);
    await leave();
    env.ffi.checkCompleter!.complete({'healthy': true});
    await tester.pump();
    await tester.pump();
    expect(env.results.messages, ['Removed 2 locks.', 'Status: healthy']);

    // Clean up.
    env.ffi.pruneCompleter = Completer<void>();
    await open();
    await _openSheet(tester, 'Clean up');
    await _tapSheetButton(tester, 'Clean up');
    await tester.pump();
    expect(find.text('Cleaning up…'), findsOneWidget);
    await leave();
    env.ffi.pruneCompleter!.complete();
    await tester.pump();
    await tester.pump();
    expect(env.results.messages, [
      'Removed 2 locks.',
      'Status: healthy',
      'Cleanup completed successfully',
    ]);

    await tester.pump(const Duration(seconds: 6));
    expect(env.results.messages.length, 3);
  });

  testWidgets('row titles fit 320 px at 1.3x text scale', (tester) async {
    await _pump(tester, _Env(), size: const Size(320, 700), textScale: 1.3);
    expect(tester.takeException(), isNull);
    for (final title in [
      'Browse versions over WebDAV',
      'Repair damaged versions',
      'Repair index',
      'Unlock backup',
      'Health check',
      'Deep health check',
      'Clean up old versions',
      'Remove this backup',
    ]) {
      expectLabelNotEllipsized(tester, title);
    }
  });
}

class _RepositoriesStub extends ConsumerWidget {
  const _RepositoriesStub();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositories = ref.watch(repositoriesProvider).value;
    final selected = ref.watch(selectedRepositoryProvider).value;
    return Scaffold(
      body: Column(
        children: [
          Text(
            repositories == null
                ? 'repos:loading'
                : 'repos:${repositories.isEmpty ? '(none)' : repositories.map((r) => r.name).join(', ')}',
          ),
          Text('selected:${selected?.name ?? 'none'}'),
          TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const RepositorySettingsScreen(repository: _repository),
              ),
            ),
            child: const Text('open-settings'),
          ),
        ],
      ),
    );
  }
}
