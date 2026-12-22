import 'dart:async';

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

  final Completer<String> extract = Completer<String>();
  int cancels = 0;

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
  Future<Map<String, dynamic>> getExtractProgress() async => {
    'active': true,
    'files_finished': 1,
    'files_total': 3,
    'bytes_written': 1200,
    'bytes_total': 2800,
    'current_path': '/photo.jpg',
  };

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) => extract.future;

  @override
  Future<bool> cancelOperation(String kind) async {
    cancels++;
    if (!extract.isCompleted) {
      extract.completeError(Exception('cancelled'));
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const repository = RepositoryConfig(
    id: 'local-backup',
    name: 'MacBook Pro',
    path: '/Users/maa/Backups',
  );

  testWidgets(
    'opening a file shows progress on its row and never a blocking dialog',
    (tester) async {
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      final ffi = _FakeFfiRepository();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(database),
            ffiRepositoryProvider.overrideWithValue(ffi),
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

      expect(find.text('photo.jpg'), findsOneWidget);

      await tester.tap(find.text('photo.jpg'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.textContaining('complete'), findsOneWidget);
      expect(find.textContaining('Current: /photo.jpg'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(ffi.cancels, 1);
    },
  );
}
