import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_detection_service.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/settings/presentation/never_back_up_section.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

import '../../../support/text_fit.dart';

class _FakeRepositories implements RepositoryConfigService {
  _FakeRepositories(this.repositories);

  final List<RepositoryConfig> repositories;
  final saved = <ExcludeRules>[];
  Object? saveError;

  @override
  Future<List<RepositoryConfig>> getRepositories() async => repositories;

  @override
  Future<RepositoryConfig?> getRepository(String id) async {
    for (final repo in repositories) {
      if (repo.id == id) return repo;
    }
    return null;
  }

  @override
  Future<void> saveExcludeRules(String repositoryId, ExcludeRules rules) async {
    if (saveError != null) throw saveError!;
    saved.add(rules);
    final index = repositories.indexWhere((repo) => repo.id == repositoryId);
    if (index < 0) return;
    final updated = [...repositories];
    updated[index] = updated[index].copyWith(excludeRules: rules);
    repositories
      ..clear()
      ..addAll(updated);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDetection implements IgnoreDetectionService {
  _FakeDetection([this.result = const IgnoreDetectionResult.empty()]);

  IgnoreDetectionResult result;

  @override
  Future<IgnoreDetectionResult> detectPaths(
    List<String> paths, {
    bool recursive = false,
  }) async => result;

  @override
  Future<IgnoreDetectionResult> detectUploadedFiles(List<String> files) async =>
      result;
}

RepositoryConfig _repo({ExcludeRules? rules}) => RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/data/Backups',
  excludeRules: rules ?? const ExcludeRules.empty(),
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  // The key store call runs in the background; its answer must not depend on
  // an engine library being there.
  setUp(() => FFIBridge.debugSyncCallOverride = (_, _) => {'success': true});
  tearDown(() => FFIBridge.debugSyncCallOverride = null);

  late AppDatabase database;
  late _FakeRepositories repositories;

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    await SyncPolicyService(
      database: database,
    ).savePolicy('repo-1', const SyncPolicy(syncSources: ['/data/Documents']));
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pumpSection(
    WidgetTester tester, {
    required RepositoryConfig repository,
    _FakeDetection? detection,
    Size size = const Size(390, 900),
    double textScale = 1,
    bool pushed = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    repositories = _FakeRepositories([repository]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(repositories),
          syncPolicyServiceProvider.overrideWithValue(
            SyncPolicyService(database: database),
          ),
          ignoreDetectionServiceProvider.overrideWithValue(
            detection ?? _FakeDetection(),
          ),
        ],
        child: MaterialApp(
          theme: _theme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            key: rootToastAnchorKey,
            body: pushed
                ? const Text('settings')
                : SingleChildScrollView(
                    child: NeverBackUpSection(repository: repository),
                  ),
          ),
        ),
      ),
    );
    if (pushed) {
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push<void>(
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  body: SingleChildScrollView(
                    child: NeverBackUpSection(repository: repository),
                  ),
                ),
              ),
            ),
      );
    }
    await tester.pumpAndSettle();
  }

  testWidgets('shows the caption, entries and the always-followed note', (
    tester,
  ) async {
    await pumpSection(
      tester,
      repository: _repo(
        rules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('/data/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
        ),
      ),
    );
    expect(find.text('NEVER BACK UP'), findsOneWidget);
    expect(find.text('/data/Videos/raw'), findsOneWidget);
    expect(find.text('*.tmp'), findsOneWidget);
    expect(find.text('node_modules'), findsOneWidget);
    expect(find.text('Add path'), findsOneWidget);
    expect(
      find.text('Choose a file or folder, or type a pattern.'),
      findsOneWidget,
    );
    expect(
      find.text('.syncterignore files are always followed.'),
      findsOneWidget,
    );
  });

  testWidgets('follow switches stay hidden until detection finds the file', (
    tester,
  ) async {
    await pumpSection(tester, repository: _repo());
    expect(find.text('Follow .gitignore rules'), findsNothing);
    expect(find.text('Follow .stignore rules'), findsNothing);
    expect(repositories.saved, isEmpty);
  });

  testWidgets('a found file shows its switch and saving sets the answer', (
    tester,
  ) async {
    await pumpSection(
      tester,
      repository: _repo(),
      detection: _FakeDetection(
        const IgnoreDetectionResult(hasGitignore: true),
      ),
    );
    expect(find.text('Follow .gitignore rules'), findsOneWidget);
    expect(find.text('Follow .stignore rules'), findsNothing);
    await tester.tap(find.text('Follow .gitignore rules'));
    await tester.pump();
    expect(repositories.saved.single.followGitignore, isTrue);
  });

  testWidgets('remove saves at once and Undo restores the exact old rules', (
    tester,
  ) async {
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/data/Videos/raw'),
        ExcludeEntry.pattern('*.tmp'),
        ExcludeEntry.pattern('node_modules'),
      ],
      followGitignore: true,
      followStignore: false,
    );
    await pumpSection(tester, repository: _repo(rules: rules));
    await tester.tap(find.byTooltip('Remove node_modules'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('node_modules'), findsNothing);
    expect(find.text('Removed node_modules'), findsOneWidget);
    expect(repositories.saved.single.entries, rules.entries.sublist(0, 2));
    expect(repositories.saved.single.followGitignore, isTrue);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repositories.saved.last, rules);
    expect(find.text('node_modules'), findsOneWidget);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'Undo after leaving the page ${fails ? 'says when it fails' : 'saves'}',
      (tester) async {
        const rules = ExcludeRules(
          entries: [
            ExcludeEntry.path('/data/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
          ],
        );
        await pumpSection(
          tester,
          repository: _repo(rules: rules),
          pushed: true,
        );
        await tester.tap(find.byTooltip('Remove /data/Videos/raw'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(repositories.saved.single.entries, rules.entries.sublist(1));

        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(NeverBackUpSection), findsNothing);
        if (fails) repositories.saveError = StateError('database');
        await tester.tap(find.text('UNDO'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(tester.takeException(), isNull);
        expect(
          find.text('Your changes were not saved. Try again.'),
          fails ? findsOneWidget : findsNothing,
        );
        if (!fails) expect(repositories.saved.last, rules);
        await tester.pumpAndSettle(const Duration(seconds: 1));
      },
    );
  }

  testWidgets('Add path → Type a pattern appends and saves the entry', (
    tester,
  ) async {
    await pumpSection(tester, repository: _repo());
    await tester.tap(find.text('Add path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type a pattern'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '*.tmp');
    await tester.pump();
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(find.text('*.tmp'), findsOneWidget);
    expect(repositories.saved.single.entries, [
      const ExcludeEntry.pattern('*.tmp'),
    ]);
  });

  testWidgets('a pattern the engine refuses is not saved', (tester) async {
    FFIBridge.debugSyncCallOverride = (name, input) => {
      'success': true,
      if (name == 'RcloneDetectIgnoreFiles')
        'data': {
          'folders': <Object>[],
          'invalid_patterns': [
            for (final pattern
                in (jsonDecode(input) as Map)['patterns'] as List)
              {'pattern': pattern, 'reason': 'syntax error in pattern'},
          ],
        },
    };
    await pumpSection(tester, repository: _repo());
    await tester.tap(find.text('Add path'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type a pattern'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'photo[1');
    await tester.pump();
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(find.textContaining("This pattern can't be read."), findsOneWidget);
    expect(repositories.saved, isEmpty);
  });

  testWidgets('section holds at 320 px with 1.3x text', (tester) async {
    await pumpSection(
      tester,
      repository: _repo(
        rules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('/data/Videos/raw'),
            ExcludeEntry.pattern('node_modules'),
          ],
        ),
      ),
      detection: _FakeDetection(
        const IgnoreDetectionResult(hasGitignore: true, hasStignore: true),
      ),
      size: const Size(320, 900),
      textScale: 1.3,
    );
    expectNoEllipsizedText(tester);
  });
}
