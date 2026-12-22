import 'dart:ui' show SemanticsAction;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/presentation/version_history_screen.dart';
import 'package:syncter/src/features/dashboard/application/device_name_provider.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';

import '../../../support/text_fit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });
  const repository = RepositoryConfig(
    id: 'local-repository',
    name: 'Personal archive',
    path: '/home/alex/Backups',
  );
  const stats = DashboardStats(
    totalSnapshots: 2,
    totalSizeBytes: 4 * 1024 * 1024 * 1024,
    daysSinceLastBackup: 3,
    totalFileCount: 12480,
    compressionSpaceSaving: 36,
    compressionRatio: 1.56,
    statsLoaded: true,
  );

  testWidgets('repository grid stays compact without active-state controls', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final container = ProviderContainer(
      overrides: [
        repositoriesProvider.overrideWith((ref) async => [repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => repository.id,
        ),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => const []),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
        deviceNameLookupProvider.overrideWith(
          (ref) => () async => repository.name,
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(repository.id);

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      await _pumpAtSize(
        tester,
        size: size,
        container: container,
        child: const DashboardScreen(),
      );

      expect(find.text('Backups'), findsOneWidget);
      // The list names the selected location; the wide pane names it too.
      expect(find.text(repository.name), findsWidgets);
      expect(find.textContaining('2 versions'), findsOneWidget);
      expect(find.text('Active'), findsNothing);
      expect(find.text('Selected'), findsNothing);
      expect(find.text('Open'), findsNothing);
      final repositorySemantics = tester.getSemantics(
        find.bySemanticsLabel('Open Personal archive, This device'),
      );
      expect(
        repositorySemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    }
    semantics.dispose();
  });

  testWidgets('repository detail reads as a compact file-browser level', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final snapshots = [
      SnapshotSummary(
        id: 'snapshot-new',
        time: DateTime(2026, 8, 10, 9),
        paths: const ['/home/alex/Documents'],
        hostname: 'Alex laptop',
      ),
      SnapshotSummary(
        id: 'snapshot-old',
        time: DateTime(2026, 8, 3, 9),
        paths: const ['/home/alex/Documents'],
        hostname: 'Alex laptop',
      ),
    ];
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => snapshots),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
      ],
    );
    addTearDown(container.dispose);

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      await _pumpAtSize(
        tester,
        size: size,
        container: container,
        child: const RepositoryDetailScreen(repository: repository),
      );

      expect(find.text(repository.name), findsOneWidget);
      expect(find.text('This device · Local disk'), findsOneWidget);
      expect(find.text('36%'), findsOneWidget);
      expect(find.text('4.0 GB'), findsOneWidget);
      expect(find.text('VERSIONS'), findsOneWidget);
      expect(find.text('/home/alex/Documents'), findsOneWidget);
      expect(find.textContaining('2 versions'), findsWidgets);
      final snapshotActions = tester.getSemantics(
        find.byTooltip('Version actions'),
      );
      expect(snapshotActions.label, contains('Version actions'));
      expect(
        snapshotActions.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.takeException(), isNull);
    }
    // Dispose FolderSyncSection's database stream before the binding checks
    // for pending timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    semantics.dispose();
  });

  testWidgets('loaded zero compression saving remains a real zero', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => const []),
        repositoryStatsProvider(repository).overrideWith(
          (ref) async => stats.copyWith(compressionSpaceSaving: 0),
        ),
      ],
    );
    addTearDown(container.dispose);

    await _pumpAtSize(
      tester,
      size: const Size(390, 844),
      container: container,
      child: const RepositoryDetailScreen(repository: repository),
    );

    expect(find.text('0%'), findsOneWidget);
    expect(
      find.bySemanticsLabel('0 percent storage saved by compression'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    semantics.dispose();
  });
  testWidgets('embedded Backup title fits 320 px at 1.3x text', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        repositoriesProvider.overrideWith((ref) async => [repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => repository.id,
        ),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => const []),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await _pumpAtSize(
      tester,
      size: const Size(320, 700),
      textScale: 1.3,
      container: container,
      child: const DashboardScreen(embedded: true),
    );
    expect(tester.takeException(), isNull);
    expectLabelNotEllipsized(tester, 'Backup');
  });

  testWidgets('Recover and Back up fit 320 px at 1.3x text', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => const []),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
      ],
    );
    addTearDown(container.dispose);
    await _pumpAtSize(
      tester,
      size: const Size(320, 700),
      textScale: 1.3,
      container: container,
      child: const RepositoryDetailScreen(repository: repository),
    );
    expect(tester.takeException(), isNull);
    expectLabelNotEllipsized(tester, 'RECOVER');
    expectLabelNotEllipsized(tester, 'BACK UP');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('version history title and dates fit 320 px at 1.3x text', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final versions = [
      SnapshotSummary(
        id: 'snapshot-new',
        time: DateTime(2026, 12, 15, 9, 41),
        paths: const ['/home/alex/Documents'],
        hostname: 'Alex laptop',
      ),
      SnapshotSummary(
        id: 'snapshot-old',
        time: DateTime(2026, 12, 14, 8, 2),
        paths: const ['/home/alex/Documents'],
        hostname: 'Alex laptop',
      ),
    ];
    final group = SnapshotGroup(
      groupKey: 'host:Alex laptop',
      hostname: 'Alex laptop',
      paths: const ['/home/alex/Documents'],
      versions: versions,
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => versions),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
      ],
    );
    addTearDown(container.dispose);
    await _pumpAtSize(
      tester,
      size: const Size(320, 700),
      textScale: 1.3,
      container: container,
      child: VersionHistoryScreen(repository: repository, group: group),
    );
    expect(tester.takeException(), isNull);
    expectLabelNotEllipsized(tester, 'Alex laptop');
    expectNoEllipsizedText(tester, context: 'version history');
  });
}

Future<void> _pumpAtSize(
  WidgetTester tester, {
  required Size size,
  required ProviderContainer container,
  required Widget child,
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}
