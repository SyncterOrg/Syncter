import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/alex/Backups',
);

final _snapshots = [
  SnapshotSummary(
    id: 'snapshot-new',
    time: DateTime(2026, 12, 14, 9, 41),
    paths: const ['/Users/alex/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['photos'],
  ),
  SnapshotSummary(
    id: 'snapshot-old',
    time: DateTime(2026, 12, 13, 18, 20),
    paths: const ['/Users/alex/Pictures'],
    hostname: 'MacBook Pro',
    tags: const ['work'],
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'backup detail filters move behind the filter icon and show chips',
    (tester) async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositorySnapshotsProvider(_repository)
              .overrideWith((ref) async => _snapshots),
          repositoryStatsProvider(_repository).overrideWith(
            (ref) async => const DashboardStats(
              totalSnapshots: 2,
              totalSizeBytes: 1024,
              daysSinceLastBackup: 0,
              totalFileCount: 2,
              statsLoaded: true,
            ),
          ),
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
            home: const RepositoryDetailScreen(repository: _repository),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byTooltip('Filters'), findsOneWidget);
      expect(find.text('Host:'), findsNothing);
      expect(find.text('Tag:'), findsNothing);
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();

      final sheet = find.byKey(toneSheetKey);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Host')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Tag')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Group by')),
        findsOneWidget,
      );
      // The design sheet keeps one row per filter; the row opens its choices.
      await tester.tap(find.descendant(of: sheet, matching: find.text('Tag')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: sheet, matching: find.text('photos')).last,
      );
      await tester.pump();
      await tester.tap(find.descendant(of: sheet, matching: find.text('DONE')));
      await tester.pumpAndSettle();

      expect(find.text('Tag: photos'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Remove filter Tag: photos'),
        findsOneWidget,
      );
      await tester.tap(find.bySemanticsLabel('Remove filter Tag: photos'));
      await tester.pumpAndSettle();
      expect(find.text('Tag: photos'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    },
  );
}
