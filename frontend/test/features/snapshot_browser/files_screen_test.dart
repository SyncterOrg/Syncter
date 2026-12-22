import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/files_screen.dart';

void main() {
  const repository = RepositoryConfig(
    id: 'local-backup',
    name: 'MacBook Pro',
    path: '/Users/maa/Backups',
  );

  testWidgets(
    'Files first run with no places shows the first-run rows without a caption',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            placeSectionsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(home: FilesScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Files'), findsOneWidget);
      expect(find.text('No places yet'), findsNothing);
      expect(find.text('Add a folder'), findsOneWidget);
      expect(find.text('Add a connection'), findsOneWidget);
    },
  );

  testWidgets('Files shows a calm empty state for a backup without versions', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedRepositoryProvider.overrideWithValue(
            const AsyncData<RepositoryConfig?>(repository),
          ),
          repositorySnapshotsProvider(repository)
              .overrideWith((ref) async => const <SnapshotSummary>[]),
        ],
        child: MaterialApp(home: BackupFilesScreen(repository: repository)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('No files yet'), findsOneWidget);
    expect(find.text('GO TO BACKUP'), findsOneWidget);
  });

  testWidgets('Files snapshot load error shares the error frame', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          selectedRepositoryProvider.overrideWithValue(
            const AsyncData<RepositoryConfig?>(repository),
          ),
          repositoriesProvider.overrideWith((ref) async => const [repository]),
          repositorySnapshotsProvider(repository)
              .overrideWith((ref) async => throw Exception('offline')),
        ],
        child: MaterialApp(home: BackupFilesScreen(repository: repository)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text("Couldn't load this backup"), findsOneWidget);
    expect(
      find.text('Choose a backup again and try once more.'),
      findsOneWidget,
    );
    expect(find.text('TRY AGAIN'), findsOneWidget);
  });
}
