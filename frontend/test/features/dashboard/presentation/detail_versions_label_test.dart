import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/activity/application/activity_history.dart';
import 'package:syncter/src/features/activity/application/latest_run_providers.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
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
];

class _NoHistoryCuts extends ActivityHistoryCuts {
  @override
  Map<String, DateTime> build() => const <String, DateTime>{};
}

/// The Backup tab sits beside the 72 px shell rail, so the detail screen
/// gets the remaining width.
Future<void> _pumpDetail(WidgetTester tester, Size size) async {
  // The screen reads the database through these providers. A real database
  // in testWidgets never completes its futures, so each one is overridden.
  final container = ProviderContainer(
    overrides: [
      repositorySnapshotsProvider(_repository)
          .overrideWith((ref) async => _snapshots),
      activityFeedProvider(_repository)
          .overrideWith((ref) async => const <ActivityFeedItem>[]),
      latestBackupRunProvider(_repository.id).overrideWith((ref) async => null),
      activityHistoryCutsProvider.overrideWith(_NoHistoryCuts.new),
      repositoryStatsProvider(_repository).overrideWith(
        (ref) async => const DashboardStats(
          totalSnapshots: 1,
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
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: Row(
          children: [
            const SizedBox(width: 72),
            const Expanded(
              child: RepositoryDetailScreen(repository: _repository),
            ),
          ],
        ),
      ),
    ),
  );
  // Timed pumps only: the screen has animations that never settle.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Lines the rendered label wraps to at its laid-out width.
int _lineCount(WidgetTester tester, String text) {
  final label = tester.renderObject<RenderParagraph>(find.text(text));
  final painter = TextPainter(
    text: label.text,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: label.size.width);
  return painter.computeLineMetrics().length;
}

/// The screen leaves a timer behind; unmounting it before the test ends
/// keeps the invariant check quiet.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('VERSIONS stays on one line at 853 by 480 beside the rail', (
    tester,
  ) async {
    await _pumpDetail(tester, const Size(853, 480));

    expect(_lineCount(tester, 'VERSIONS'), 1);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('VERSIONS stays on one line at 1440 wide', (tester) async {
    await _pumpDetail(tester, const Size(1440, 900));

    expect(_lineCount(tester, 'VERSIONS'), 1);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });
}
