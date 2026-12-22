import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/application/other_device_backups.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';

const _theirs = OtherDeviceBackup(
  id: 'theirs',
  name: 'Phone photos',
  ownerDeviceName: 'Pixel 9',
  storageType: 'local',
  storageName: 'On device',
  lastResult: 'success',
);

/// Records each open; [failWith] makes the open fail with that engine code.
class _FakeRepository implements FFIRepository {
  _FakeRepository({this.failWith});

  final String? failWith;
  final opened = <String>[];

  @override
  Future<OpenedBackup> openBackup(String backupId) async {
    opened.add(backupId);
    final code = failWith;
    if (code != null) throw FfiException('refused', code: code);
    return const OpenedBackup(
      remote: 'conn_theirs',
      path: 'restic-backups',
      thisDevice: false,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pump(WidgetTester tester, _FakeRepository repository) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          otherDeviceBackupsProvider.overrideWith((ref) async => [_theirs]),
          ffiRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(body: OtherDeviceBackupsSection()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('a backup only on its device says so and does not open', (
    tester,
  ) async {
    final repository = _FakeRepository(failWith: 'BACKUP_ON_OTHER_DEVICE');
    await pump(tester, repository);

    expect(find.text('Phone photos'), findsOneWidget);
    await tester.tap(find.text('Phone photos'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repository.opened, ['theirs']);
    expect(find.text('Only on Pixel 9'), findsOneWidget);

    await tester.tap(find.text('Phone photos'));
    await tester.pump();
    expect(repository.opened, ['theirs'], reason: 'the row is closed now');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a backup whose storage login is missing names the device that has it',
    (tester) async {
      final repository = _FakeRepository(failWith: 'LOGIN_NOT_FOUND');
      await pump(tester, repository);

      await tester.tap(find.text('Phone photos'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(repository.opened, ['theirs']);
      expect(find.text('Only on Pixel 9'), findsNothing);
      expect(
        find.textContaining(
          "This device doesn't have the login for its storage. Pixel 9 has it.",
        ),
        findsOneWidget,
      );
    },
  );
}
