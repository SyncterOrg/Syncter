import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/restore/presentation/restore_screen.dart';

void main() {
  const repository = RepositoryConfig(
    id: 'local-backup',
    name: 'MacBook Pro',
    path: '/Users/maa/Backups',
    password: 'test-password',
  );
  final snapshot = SnapshotSummary(
    id: '3f2a1b9c0000',
    time: DateTime(2026, 11, 21, 21, 14),
  );

  Future<void> pumpSheet(WidgetTester tester, {required bool delete}) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RestoreConfirmationSheet(
            repository: repository,
            snapshot: snapshot,
            baseDestination: '/Users/maa/Restore',
            isDirectBrowser: false,
            createdAt: DateTime(2026, 11, 25, 10),
            deleteNotInVersion: delete,
          ),
        ),
      ),
    );
  }

  testWidgets('confirmation warns that extra files will be deleted', (
    tester,
  ) async {
    await pumpSheet(tester, delete: true);

    expect(find.textContaining('will be permanently deleted'), findsOneWidget);
    expect(find.text('Recover and delete'), findsOneWidget);
    expect(find.text('Recover anyway'), findsNothing);
  });

  testWidgets('confirmation omits the delete warning when the option is off', (
    tester,
  ) async {
    await pumpSheet(tester, delete: false);

    expect(find.textContaining('will be permanently deleted'), findsNothing);
    // A new subfolder is the default and overwrites nothing.
    expect(find.text('Recover'), findsOneWidget);

    await tester.tap(find.text('Recover into a new subfolder'));
    await tester.pumpAndSettle();
    expect(find.text('Recover anyway'), findsOneWidget);
  });
}
