import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/activity/application/activity_history.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';

const _repo = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/backups/mac',
);

List<ActivityFeedItem> _feed() => [
  ActivityFeedItem(
    id: 'backup-1',
    kind: ActivityKind.backup,
    title: 'Backup succeeded',
    detail: 'Scheduled',
    time: DateTime.now().subtract(const Duration(hours: 3)),
    snapshotId: 'snapshot-1',
  ),
  ActivityFeedItem(
    id: 'sync-1',
    kind: ActivityKind.sync,
    title: 'Sync finished',
    detail: 'Started by you',
    time: DateTime.now().subtract(const Duration(hours: 4)),
  ),
];

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  AppDatabase database,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      activityFeedProvider(_repo).overrideWith((ref) async => _feed()),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: _theme(),
        home: const ActivityScreen(repository: _repo),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return container;
}

Future<void> _openAndClear(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('activity.menu')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(find.text('Refresh'), findsOneWidget);
  await tester.tap(find.text('Clear history'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

Future<void> _waitForLoad(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('Clear history hides history entries and Undo brings them back', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = await _pump(tester, database);
    addTearDown(container.dispose);

    expect(find.text('Backup succeeded'), findsOneWidget);
    expect(find.text('Sync finished'), findsOneWidget);

    await _openAndClear(tester);

    expect(find.text('HISTORY'), findsNothing);
    expect(find.text('Backup succeeded'), findsNothing);
    expect(find.text('Sync finished'), findsNothing);
    expect(find.text('History cleared'), findsOneWidget);
    expect(find.text('UNDO'), findsOneWidget);

    await tester.tap(find.text('UNDO'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));
    expect(find.text('Backup succeeded'), findsOneWidget);
    expect(find.text('Sync finished'), findsOneWidget);
    expect(find.text('History cleared'), findsNothing);

    // Undo must not persist a cutoff.
    final rows = await tester.runAsync(
      () => database.select(database.appPreferences).get(),
    );
    expect(rows, isEmpty);
  });

  testWidgets('Clear history survives a restart once the Undo window passes', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = await _pump(tester, database);

    await _openAndClear(tester);
    expect(find.text('History cleared'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    await _waitForLoad(tester);

    final rows = await tester.runAsync(
      () => database.select(database.appPreferences).get(),
    );
    expect(rows, hasLength(1));
    expect(rows!.single.key, '$activityHistoryClearedPrefix${_repo.id}');
    expect(int.tryParse(rows.single.value), isNotNull);

    await tester.pumpWidget(const SizedBox());
    container.dispose();

    // Simulate a restart: a fresh container over the same database.
    final restarted = await _pump(tester, database);
    addTearDown(restarted.dispose);
    await _waitForLoad(tester);

    expect(find.text('Backup succeeded'), findsNothing);
    expect(find.text('Sync finished'), findsNothing);
  });
}
