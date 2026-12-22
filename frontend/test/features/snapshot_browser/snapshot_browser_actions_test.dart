import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

class _FakeRepositoryConfigService implements RepositoryConfigService {

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFfiRepository implements FFIRepository {
  // No backup is in a workspace here; the copy-out approval check reads this.
  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => const [];

  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async => const DirectoryEntriesResult(
    treeId: 'tree-1',
    entries: [
      {
        'name': 'photo.jpg',
        'type': 'file',
        'size': 2800,
        'mtime': '2026-12-11T09:41:00Z',
        '_parent_tree_id': 'tree-1',
      },
    ],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const repository = RepositoryConfig(
    id: 'local-backup',
    name: 'MacBook Pro',
    path: '/Users/maa/Backups',
  );

  Future<void> pumpBrowser(WidgetTester tester) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
          repositoryConfigServiceProvider.overrideWithValue(
            _FakeRepositoryConfigService(),
          ),
        ],
        child: const MaterialApp(
          home: SnapshotBrowserScreen(
            snapshotID: 'snapshot-1',
            snapshotLabel: 'Fri, Dec 11, 6:12 PM',
            repository: repository,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('entry actions open a popover menu and Details opens a sheet', (
    tester,
  ) async {
    await pumpBrowser(tester);
    expect(find.text('photo.jpg'), findsOneWidget);

    await tester.tap(find.byTooltip('More actions for photo.jpg'));
    await tester.pumpAndSettle();

    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Recover this version'), findsOneWidget);
    expect(find.text('Details'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();

    expect(find.text('photo.jpg'), findsAtLeastNWidgets(1));
    expect(find.textContaining('/photo.jpg'), findsOneWidget);
    expect(find.text('CLOSE'), findsOneWidget);

    await tester.tap(find.text('CLOSE'));
    await tester.pumpAndSettle();
    expect(find.text('CLOSE'), findsNothing);
  });

  testWidgets('View and sort opens the tone sheet with Apply and Cancel', (
    tester,
  ) async {
    await pumpBrowser(tester);

    await tester.tap(find.byTooltip('View, sort and filter'));
    await tester.pumpAndSettle();

    expect(find.text('View & sort'), findsOneWidget);
    expect(find.text('Mosaic'), findsOneWidget);
    expect(find.text('List'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('Columns'), findsOneWidget);
    expect(find.text('Desktop only'), findsOneWidget);
    expect(find.text('Oldest first'), findsOneWidget);
    expect(find.text('Photos'), findsOneWidget);
    expect(find.text('APPLY'), findsOneWidget);
    expect(find.text('CANCEL'), findsOneWidget);

    await tester.tap(find.text('Gallery'));
    await tester.pump();
    await tester.tap(find.text('Photos'));
    await tester.pump();
    await tester.ensureVisible(find.text('APPLY'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('APPLY'));
    await tester.pumpAndSettle();

    expect(find.text('View & sort'), findsNothing);
    expect(find.text('photo.jpg'), findsOneWidget);
  });
}
