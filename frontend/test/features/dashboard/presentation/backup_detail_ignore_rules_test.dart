import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/latest_run_providers.dart';
import 'package:syncter/src/features/activity/domain/latest_run.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';

import '../../../support/text_fit.dart';

const _baseRepository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/alex/Backups',
);

RepositoryConfig _repo({ExcludeRules? rules}) => _baseRepository.copyWith(
  excludeRules: rules ?? const ExcludeRules.empty(),
);

final _snapshots = [
  SnapshotSummary(
    id: 'snapshot-new',
    time: DateTime(2026, 12, 14, 9, 41),
    paths: const ['/Users/alex/Pictures'],
    hostname: 'MacBook Pro',
  ),
];

late AppDatabase _database;

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _pumpDetail(
  WidgetTester tester, {
  required RepositoryConfig repository,
  LatestBackupRun? latestRun,
  double textScale = 1,
}) async {
  final database = _database;
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      repositorySnapshotsProvider(
        repository,
      ).overrideWith((ref) async => _snapshots),
      repositoryStatsProvider(repository).overrideWith(
        (ref) async => const DashboardStats(
          totalSnapshots: 1,
          totalSizeBytes: 1024,
          daysSinceLastBackup: 0,
          totalFileCount: 2,
          statsLoaded: true,
        ),
      ),
      latestBackupRunProvider(
        repository.id,
      ).overrideWith((ref) async => latestRun),
    ],
  );
  addTearDown(container.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 1200);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: RepositoryDetailScreen(repository: repository),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);
  setUp(() {
    _database = AppDatabase.test(NativeDatabase.memory());
  });
  tearDown(() async {
    await _database.close();
  });

  testWidgets('backup detail names the rules that apply', (tester) async {
    await _pumpDetail(
      tester,
      repository: _repo(
        rules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('/Users/alex/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
          followGitignore: true,
        ),
      ),
    );
    final line = tester.widget<Text>(
      find.text('Never backs up 3 paths · Follows .gitignore'),
    );
    expect(line.style?.fontSize, 12.5);
    expect(line.style?.color, isNotNull);
    expect(find.textContaining('ignore-file problem'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('no rules reads No exclude rules', (tester) async {
    await _pumpDetail(tester, repository: _repo());
    expect(find.text('No exclude rules'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('ignore problems add the amber line and open the sheet', (
    tester,
  ) async {
    final run = LatestBackupRun(
      finishedAt: DateTime.now(),
      ignoreProblems: const [
        IgnoreProblem(
          file: '/Users/alex/Work/.gitignore',
          kind: IgnoreProblemKind.invalidLine,
          line: 3,
        ),
        IgnoreProblem(
          file: '/Users/alex/Work/.stignore',
          kind: IgnoreProblemKind.unreadable,
        ),
        IgnoreProblem(
          file: '/Users/alex/Work/sub/.stignore',
          kind: IgnoreProblemKind.includeCycle,
          include: 'shared.ignore',
        ),
      ],
    );
    await _pumpDetail(
      tester,
      repository: _repo(
        rules: const ExcludeRules(
          entries: [ExcludeEntry.pattern('*.tmp')],
          followGitignore: true,
        ),
      ),
      latestRun: run,
    );
    final amber = tester.widget<Text>(
      find.text('3 ignore-file problems · View'),
    );
    expect(amber.style?.color, ToneRole.amber.accent(Brightness.dark));
    expect(amber.style?.fontWeight, FontWeight.w500);
    await tester.tap(find.text('3 ignore-file problems · View'));
    await tester.pumpAndSettle();
    expect(find.byKey(toneSheetKey), findsOneWidget);
    expect(find.text('IGNORE FILES'), findsOneWidget);
    expect(find.text("Line 3 · This line can't be read"), findsOneWidget);
    expect(find.text('Include “shared.ignore” loops back'), findsOneWidget);
    expect(find.text('Edit rules'), findsOneWidget);
    await _disposeTree(tester);
  });

  testWidgets('backup detail rules hold at 320 px with 1.3x text', (
    tester,
  ) async {
    await _pumpDetail(
      tester,
      repository: _repo(
        rules: const ExcludeRules(
          entries: [
            ExcludeEntry.path('/Users/alex/Videos/raw'),
            ExcludeEntry.pattern('*.tmp'),
            ExcludeEntry.pattern('node_modules'),
          ],
          followGitignore: true,
        ),
      ),
      latestRun: LatestBackupRun(
        finishedAt: DateTime.now(),
        ignoreProblems: const [
          IgnoreProblem(
            file: '/Users/alex/Work/.gitignore',
            kind: IgnoreProblemKind.unreadable,
          ),
        ],
      ),
      textScale: 1.3,
    );
    expectNoEllipsizedText(tester);
    await _disposeTree(tester);
  });
}
