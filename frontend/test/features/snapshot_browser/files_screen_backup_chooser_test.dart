import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/files_screen.dart';

class _FakeFfiRepository implements FFIRepository {
  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async => const DirectoryEntriesResult(entries: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRepositoryConfigService implements RepositoryConfigService {
  String? selectedId;

  @override
  Future<void> setSelectedRepositoryId(String? id) async => selectedId = id;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SelectedIdNotifier extends SelectedRepositoryIdNotifier {
  _SelectedIdNotifier(this.initial);

  final String? initial;

  @override
  String? build() => initial;
}

void main() {
  const laptop = RepositoryConfig(
    id: 'laptop',
    name: 'MacBook Pro',
    path: '/backups/laptop',
    password: 'test-password',
  );
  const phone = RepositoryConfig(
    id: 'phone',
    name: 'Pixel',
    path: '/backups/phone',
    password: 'test-password',
  );

  testWidgets('the version sheet switches to another backup', (tester) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final service = _FakeRepositoryConfigService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
          repositoryConfigServiceProvider.overrideWithValue(service),
          repositoriesProvider.overrideWith(
            (ref) async => const [laptop, phone],
          ),
          selectedRepositoryIdProvider.overrideWith(
            () => _SelectedIdNotifier(laptop.id),
          ),
          repositorySnapshotsProvider(laptop).overrideWith(
            (ref) async => [
              SnapshotSummary(
                id: 'aaaaaaa1111111',
                time: DateTime(2025, 11, 21, 21, 14),
              ),
            ],
          ),
          repositorySnapshotsProvider(phone).overrideWith(
            (ref) async => [
              SnapshotSummary(
                id: 'bbbbbbb2222222',
                time: DateTime(2025, 11, 22, 8, 30),
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Files'), findsOneWidget);
    expect(find.text('MacBook Pro · Latest version'), findsOneWidget);

    await tester.tap(find.text('Change version or backup'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a backup or version'), findsOneWidget);
    expect(find.text('MacBook Pro'), findsOneWidget);
    expect(find.text('Pixel'), findsOneWidget);
    expect(find.text('Current'), findsOneWidget);

    await tester.tap(find.text('Pixel'));
    await tester.pumpAndSettle();

    expect(service.selectedId, phone.id);
    expect(find.text('Pixel · Latest version'), findsOneWidget);
  });

  testWidgets('older versions are labelled by date, not hex id', (
    tester,
  ) async {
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
          repositoriesProvider.overrideWith((ref) async => const [laptop]),
          selectedRepositoryIdProvider.overrideWith(
            () => _SelectedIdNotifier(laptop.id),
          ),
          repositorySnapshotsProvider(laptop).overrideWith(
            (ref) async => [
              SnapshotSummary(
                id: 'aaaaaaa1111111',
                time: DateTime(2025, 11, 21, 21, 14),
              ),
              SnapshotSummary(
                id: 'aaaaaaa0000000',
                time: DateTime(2025, 11, 20, 9, 14),
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Change version'));
    await tester.pumpAndSettle();

    expect(find.text('Thu, Nov 20, 9:14 AM'), findsOneWidget);
    expect(find.textContaining('aaaaaaa0000000'), findsNothing);

    await tester.tap(find.text('Thu, Nov 20, 9:14 AM'));
    await tester.pumpAndSettle();

    expect(find.text('MacBook Pro · Thu, Nov 20, 9:14 AM'), findsOneWidget);
  });

  testWidgets('a single backup keeps the version-only sheet', (tester) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final service = _FakeRepositoryConfigService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
          repositoryConfigServiceProvider.overrideWithValue(service),
          repositoriesProvider.overrideWith((ref) async => const [laptop]),
          selectedRepositoryIdProvider.overrideWith(
            () => _SelectedIdNotifier(laptop.id),
          ),
          repositorySnapshotsProvider(laptop).overrideWith(
            (ref) async => [
              SnapshotSummary(
                id: 'aaaaaaa1111111',
                time: DateTime(2025, 11, 21, 21, 14),
              ),
            ],
          ),
        ],
        child: const MaterialApp(home: FilesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Change version'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a version'), findsOneWidget);
    expect(find.text('Backup'), findsNothing);
    expect(find.text('Pixel'), findsNothing);
  });
}
