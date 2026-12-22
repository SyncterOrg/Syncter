import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/application/other_device_backups.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/version_history_screen.dart';

const _theirs = RepositoryConfig(
  id: 'their-backup',
  name: 'Photos',
  path: '/Volumes/Photos',
);

const _mine = RepositoryConfig(
  id: 'my-backup',
  name: 'Documents',
  path: '/Users/alex/Documents',
);

final _otherBackup = OtherDeviceBackup(
  id: 'their-backup',
  name: 'Photos',
  ownerDeviceName: 'Studio iMac',
  storageType: '',
  storageName: '',
  lastResult: null,
);

Future<void> _pump(
  WidgetTester tester, {
  required RepositoryConfig repository,
  required Future<List<SnapshotSummary>> Function(Ref ref) snapshots,
  required List<OtherDeviceBackup> others,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final database = AppDatabase.test(NativeDatabase.memory());
  addTearDown(database.close);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      repositorySnapshotsProvider(repository).overrideWith(snapshots),
      otherDeviceBackupsProvider.overrideWith((ref) async => others),
    ],
  );
  addTearDown(container.dispose);
  final group = SnapshotGroup(
    groupKey: repository.id,
    hostname: 'Studio iMac',
    paths: [repository.path],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: Brightness.dark,
        ),
        home: VersionHistoryScreen(repository: repository, group: group),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('another device backup with no versions says who makes it', (
    tester,
  ) async {
    await _pump(
      tester,
      repository: _theirs,
      snapshots: (ref) async => const [],
      others: [_otherBackup],
    );
    expect(
      find.text("The device that makes this backup hasn't finished one yet."),
      findsOneWidget,
    );
    expect(find.text('Manage'), findsNothing);
  });

  testWidgets('another device backup without its login names the device', (
    tester,
  ) async {
    await _pump(
      tester,
      repository: _theirs,
      snapshots: (ref) => Future<List<SnapshotSummary>>.error(
        const FfiException('login missing', code: 'LOGIN_NOT_FOUND'),
      ),
      others: [_otherBackup],
    );
    expect(find.text("Couldn't open Photos."), findsOneWidget);
    expect(
      find.text(
        "This device doesn't have the login for its storage. "
        'Studio iMac has it.',
      ),
      findsOneWidget,
    );
    expect(find.text('Manage'), findsNothing);
  });

  testWidgets('this device backup with no versions keeps Manage', (
    tester,
  ) async {
    await _pump(
      tester,
      repository: _mine,
      snapshots: (ref) async => const [],
      others: [_otherBackup],
    );
    expect(find.text('No versions'), findsOneWidget);
    expect(find.text('Manage'), findsOneWidget);
  });
}
