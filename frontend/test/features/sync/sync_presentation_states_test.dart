import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';
import 'package:syncter/src/features/sync/presentation/sync_settings_screen.dart';

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _pump(
  WidgetTester tester, {
  required Future<List<SyncJob>> Function() jobs,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [syncJobHistoryProvider.overrideWith((ref) => jobs())],
      child: MaterialApp(theme: _theme(), home: const SyncSettingsScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('empty shows the sync empty state', (tester) async {
    await _pump(tester, jobs: () async => const <SyncJob>[]);
    expect(find.text('No sync jobs yet'), findsOneWidget);
    expect(
      find.text(
        "Run a sync from a backup's sync policy. Recent jobs will appear here.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('error shows the retry state', (tester) async {
    await _pump(tester, jobs: () async => throw Exception('offline'));
    expect(find.text('Could not load sync jobs'), findsOneWidget);
    expect(
      find.text(
        'Sync activity could not be loaded. Check your connection and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('TRY AGAIN'), findsOneWidget);
  });

  testWidgets('running row names its progress bar', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      jobs: () async => [
        SyncJob(
          id: 'job-1',
          repositoryId: 'repo-1',
          syncMode: SyncMode.twoWay,
          triggerType: 'onFileChange',
          status: SyncJobStatus.active,
          progress: 0.62,
        ),
      ],
    );
    expect(find.text('Two-way · File change'), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    expect(find.bySemanticsLabel('Sync job progress'), findsOneWidget);
    semantics.dispose();
  });
}
