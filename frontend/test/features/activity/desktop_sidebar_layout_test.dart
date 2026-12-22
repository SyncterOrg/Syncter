import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/activity/presentation/desktop_sidebar.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';

import '../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'MacBook Pro',
  path: '/Users/me/Backups',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });

  testWidgets('sidebar context facts align values to the right edge', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 900);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        repositoryStatsProvider(_repository).overrideWith(
          (ref) async => const DashboardStats(
            totalSnapshots: 12,
            totalSizeBytes: 26413932544,
            daysSinceLastBackup: 0,
            totalFileCount: 2870,
            compressionSpaceSaving: 68,
            statsLoaded: true,
          ),
        ),
        activityFeedProvider(_repository).overrideWith(
          (ref) async => const <ActivityFeedItem>[],
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                child: SidebarBackupContextCard(repository: _repository),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final card = tester.getRect(find.byType(ToneCard));
    final label = tester.getRect(find.text('Versions'));
    final value = tester.getRect(find.text('12'));
    expect(label.left - card.left, 16);
    expect(card.right - value.right, 16);
    expect(value.width, greaterThan(100));
    final lastBackup = tester.getRect(find.text('Last backup'));
    expect(lastBackup.top - label.top, 44);
  });
}
