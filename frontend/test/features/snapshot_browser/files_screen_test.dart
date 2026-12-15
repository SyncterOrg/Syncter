import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/files_screen.dart';

void main() {
  const repository = RepositoryConfig(
    id: 'local-backup',
    name: 'MacBook Pro',
    path: '/Users/maa/Backups',
    password: 'test-password',
  );

  testWidgets('Files explains how to create the first backup', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          selectedRepositoryProvider.overrideWithValue(
            const AsyncData<RepositoryConfig?>(null),
          ),
        ],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('No backups yet'), findsOneWidget);
    expect(find.text('SET UP A BACKUP'), findsOneWidget);
  });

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
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('No files yet'), findsOneWidget);
    expect(find.text('GO TO BACKUP'), findsOneWidget);
  });
}
