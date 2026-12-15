import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sync/data/synced_settings_sync_service.dart';
import 'package:syncter/src/features/sync/presentation/sync_home_screen.dart';

const _repository = RepositoryConfig(
  id: 'repo-1',
  name: 'Work files',
  path: '/backup/workfiles',
  password: 'test-password',
);

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

void main() {
  testWidgets('sync home shows Sync rules and the conflict badge', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          totalSyncConflictCountProvider.overrideWith((ref) async => 2),
        ],
        child: MaterialApp(
          theme: _theme(),
          home: const SyncHomeScreen(repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Sync'), findsOneWidget);
    expect(find.text('Work files'), findsOneWidget);
    expect(find.text('Folder sync'), findsOneWidget);
    expect(
      find.text('Mirror a working folder to your storage'),
      findsOneWidget,
    );
    expect(find.text('Sync rules'), findsOneWidget);
    expect(find.text('Sync policy'), findsNothing);
    expect(
      find.text('Advanced: mode, direction and retention'),
      findsOneWidget,
    );
    expect(find.text('Conflicts'), findsOneWidget);
    expect(find.text('Review versions that disagree'), findsOneWidget);
    expect(find.text('Sync activity'), findsOneWidget);
    expect(find.text('Jobs and outcomes from this device'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
  });
}
