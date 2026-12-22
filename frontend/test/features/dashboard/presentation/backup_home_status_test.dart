import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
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

    expect(find.text('Backup'), findsOneWidget);
    expect(find.text('No backups yet'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('backup home header counts backups when all is well', (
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

    expect(find.text('1 backup'), findsOneWidget);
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

  testWidgets('in a browser a local folder says where it opens', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        appRuntimeProfileProvider.overrideWithValue(
          AppRuntime.profileForVariant(AppVariant.webEmbedded),
        ),
        repositoriesProvider.overrideWith((ref) async => const [repository]),
        storedSelectedRepositoryIdProvider.overrideWith((ref) async => null),
        repositoryStatsProvider(repository).overrideWith((ref) async => stats),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
        activityFeedProvider(repository)
            .overrideWith((ref) async => const <ActivityFeedItem>[]),
      ],
    );
    addTearDown(container.dispose);

    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(320, 1400),
    );

    final row = find.text('Opens only in the desktop app or the CLI');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('This backup opens only in the desktop app or the CLI.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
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

  testWidgets('the selected backup pane fits at 853 by 480', (tester) async {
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
      child: _inShellBackTab(const DashboardScreen(embedded: true)),
      size: const Size(853, 480),
    );

    // The content gets about 709 px here, under the side-by-side width: the
    // pane is left out, as on phones, instead of clipped to about 150 px.
    expect(find.text('Last backup'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the selected backup pane sits beside the list at 1440 wide', (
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
      child: _inShellBackTab(const DashboardScreen(embedded: true)),
      size: const Size(1440, 900),
    );

    final contentLeft = tester.getTopLeft(find.text('1 backup')).dx;
    expect(
      tester.getTopLeft(find.text('Last backup')).dx,
      greaterThan(contentLeft + 520),
      reason: 'the 1440 design keeps the pane to the right of the 520 px list',
    );

    // A short value sits at the card's right edge, not in the middle of the row.
    final value = find.byWidgetPredicate(
      (w) => w is Text && w.textAlign == TextAlign.end && w.maxLines == 1,
    );
    final card = find.ancestor(
      of: find.text('Last backup'),
      matching: find.byType(ToneGroupCard),
    );
    expect(
      tester.getTopRight(value.first).dx,
      closeTo(tester.getTopRight(card.first).dx - 16, 2),
      reason: 'fact values end at the row padding, as on the design',
    );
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
    expect(find.text('BACK UP NOW'), findsOneWidget);
    final button = tester.widget<ToneButton>(
      find.byWidgetPredicate(
        (widget) => widget is ToneButton && widget.label == 'Back up now',
      ),
    );
    expect(button.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required ProviderContainer container,
  required Widget child,
  Size size = const Size(390, 844),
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
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// The Backup tab sits beside the 72 px shell rail; the pane's room depends on it.
Widget _inShellBackTab(Widget child) => Row(
  children: [
    const SizedBox(width: 72),
    Expanded(child: child),
  ],
);
