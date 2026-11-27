import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/quiet_ui.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';

void main() {
  const repository = RepositoryConfig(
    id: 'local-repository',
    name: 'Personal archive',
    path: '/home/alex/Backups',
    password: 'test-password',
  );
  const stats = DashboardStats(
    totalSnapshots: 2,
    totalSizeBytes: 4 * 1024 * 1024 * 1024,
    daysSinceLastBackup: 3,
    totalFileCount: 12480,
    statsLoaded: true,
  );

  testWidgets('backup home header says there are no backups yet', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        repositoriesProvider.overrideWith((ref) async => const []),
        storedSelectedRepositoryIdProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);

    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
    );

    expect(
      find.descendant(
        of: find.byType(QuietHeader),
        matching: find.text('No backups yet'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('backup home header reads up to date with the last backup time', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        repositoriesProvider.overrideWith((ref) async => const [repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => repository.id,
        ),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
        activityFeedProvider(repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(repository.id);

    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
    );

    expect(
      find.text('All backups up to date · last backup 3d ago'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('backup home header counts backups that need attention', (
    tester,
  ) async {
    final container = ProviderContainer(
      // The stats provider fails on purpose; Riverpod's automatic retry would
      // leave a pending timer behind when the test ends.
      retry: (_, _) => null,
      overrides: [
        repositoriesProvider.overrideWith((ref) async => const [repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => repository.id,
        ),
        repositoryStatsProvider(repository).overrideWith((ref) async {
          throw Exception('stats unavailable');
        }),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
        activityFeedProvider(repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
      ],
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(repository.id);

    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
    );

    expect(find.text('1 backup needs attention'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed backup list does not read as no backups', (
    tester,
  ) async {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        repositoriesProvider.overrideWith((ref) async {
          throw Exception('service unreachable');
        }),
        storedSelectedRepositoryIdProvider.overrideWith((ref) async => null),
      ],
    );
    addTearDown(container.dispose);

    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
    );

    expect(find.text("Couldn't check backups"), findsOneWidget);
    expect(find.text("Couldn't load backups"), findsOneWidget);
    expect(find.text('No backups yet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty activity offers a back up now action', (tester) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
      ],
    );
    addTearDown(container.dispose);

    await _pump(
      tester,
      container: container,
      child: const ActivityScreen(repository: repository),
    );

    expect(find.text('No activity yet'), findsOneWidget);
    expect(find.text('Back up now'), findsOneWidget);
    final button = tester.widget<QuietPrimaryButton>(
      find.byType(QuietPrimaryButton),
    );
    expect(button.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required ProviderContainer container,
  required Widget child,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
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
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}
