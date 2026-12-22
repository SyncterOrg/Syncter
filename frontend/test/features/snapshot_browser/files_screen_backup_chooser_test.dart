import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/files/application/backup_places.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/backup_versions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/files_screen.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/version_rows.dart';

import '../files/files_test_support.dart';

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
  );
  const phone = RepositoryConfig(
    id: 'phone',
    name: 'Pixel',
    path: '/backups/phone',
  );

  testWidgets('a backup place in Files opens that backup', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    // The engine answers the backup's token and its newest version's listing.
    final engine = FakeEngine({
      'backupToken': (_) => okEnvelope({'token': 'tok0123456789abc'}),
      'listStart': (_) => okEnvelope({'listing_id': 'listing-1'}),
      'listNext': (_) => okEnvelope({
        'items': [entryJson('return-2025.pdf', size: 1200000)],
        'done': true,
      }),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          locationsServiceProvider.overrideWithValue(
            LocationsService(engine.invoke),
          ),
          backupVersionsServiceProvider.overrideWithValue(
            BackupVersionsService(engine.invoke),
          ),
          ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
          repositoryConfigServiceProvider.overrideWithValue(
            _FakeRepositoryConfigService(),
          ),
          placeSectionsProvider.overrideWith(
            (ref) async => groupPlaces({
              PlaceGroup.backups: [
                PlaceItem(
                  key: laptop.id,
                  title: laptop.name,
                  target: BackupTarget(laptop),
                ),
                PlaceItem(
                  key: phone.id,
                  title: phone.name,
                  target: BackupTarget(phone),
                ),
              ],
            }),
          ),
          repositoriesProvider.overrideWith(
            (ref) async => const [laptop, phone],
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

    expect(find.text('BACKUPS'), findsOneWidget);
    await tester.tap(find.text('Pixel').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The backup opens in Files at its newest version, not in the browser.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Pixel · Latest version'), findsNothing);
    expect(
      find.textContaining('Read-only. Showing the backup from'),
      findsOneWidget,
    );
    expect(find.text('return-2025.pdf'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'an engine error opening a backup shows a toast, not the browser',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final database = AppDatabase.test(NativeDatabase.memory());
      addTearDown(database.close);
      // The engine cannot answer the backup's token, so Files has nothing to open.
      final engine = FakeEngine({
        'backupToken': (_) => failEnvelope('NOT_FOUND'),
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(database),
            locationsServiceProvider.overrideWithValue(
              LocationsService(engine.invoke),
            ),
            backupVersionsServiceProvider.overrideWithValue(
              BackupVersionsService(engine.invoke),
            ),
            ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
            repositoryConfigServiceProvider.overrideWithValue(
              _FakeRepositoryConfigService(),
            ),
            placeSectionsProvider.overrideWith(
              (ref) async => groupPlaces({
                PlaceGroup.backups: [
                  PlaceItem(
                    key: laptop.id,
                    title: laptop.name,
                    target: BackupTarget(laptop),
                  ),
                ],
              }),
            ),
            repositoriesProvider.overrideWith((ref) async => const [laptop]),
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

      await tester.tap(find.text('MacBook Pro').first);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text("That item isn't there any more."), findsOneWidget);
      expect(
        find.textContaining('Read-only. Showing the backup from'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );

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
        child: MaterialApp(home: BackupFilesScreen(repository: laptop)),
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

  testWidgets('another backup opens at its own latest version', (tester) async {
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
          for (final repository in [laptop, phone])
            repositorySnapshotsProvider(repository).overrideWith(
              (ref) async => [
                SnapshotSummary(
                  id: '${repository.id}-1',
                  time: DateTime(2025, 11, 21, 21, 14),
                ),
              ],
            ),
        ],
        child: const MaterialApp(home: BackupFilesScreen(repository: laptop)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('MacBook Pro · Latest version'), findsOneWidget);

    await tester.tap(find.text('Change version or backup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pixel'));
    await tester.pumpAndSettle();

    expect(find.text('Pixel · Latest version'), findsOneWidget);
    expect(
      tester
          .widget<SnapshotBrowserScreen>(find.byType(SnapshotBrowserScreen))
          .snapshotID,
      'phone-1',
    );
    expect(service.selectedId, 'phone');
  });

  testWidgets('a backup that ends meanwhile keeps the version on screen', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    var snapshots = [
      SnapshotSummary(id: 'first', time: DateTime(2025, 11, 21, 21, 14)),
    ];
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        ffiRepositoryProvider.overrideWithValue(_FakeFfiRepository()),
        repositoryConfigServiceProvider.overrideWithValue(
          _FakeRepositoryConfigService(),
        ),
        repositoriesProvider.overrideWith((ref) async => const [laptop]),
        repositorySnapshotsProvider(laptop)
            .overrideWith((ref) async => snapshots),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: BackupFilesScreen(repository: laptop)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final browser = tester.state(find.byType(SnapshotBrowserScreen));

    snapshots = [
      SnapshotSummary(id: 'second', time: DateTime(2025, 11, 21, 22, 14)),
      ...snapshots,
    ];
    container.invalidate(repositorySnapshotsProvider(laptop));
    await tester.pumpAndSettle();

    expect(tester.state(find.byType(SnapshotBrowserScreen)), same(browser));
    expect(find.text('MacBook Pro · Fri, Nov 21, 9:14 PM'), findsOneWidget);
  });

  testWidgets('thousands of versions build only the rows on screen', (
    tester,
  ) async {
    final built = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showToneSheet<void>(
              context,
              title: 'Choose a version',
              builder: (_) => VersionRows(
                itemCount: 5000,
                itemBuilder: (_, index) {
                  built.add(index);
                  return SizedBox(height: 56, child: Text('Version $index'));
                },
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(built.length, lessThan(40));
    await tester.scrollUntilVisible(
      find.text('Version 60'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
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
        child: MaterialApp(home: BackupFilesScreen(repository: laptop)),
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
