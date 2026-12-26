import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:riverpod/misc.dart' show Override;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/setup/presentation/setup_screen.dart';

import '../../../support/fake_storage_access.dart';

/// Create answers REPOSITORY_EXISTS: the engine found a backup there.
class _ExistingBackupRepository extends Fake implements FFIRepository {
  @override
  Future<String> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async => '{"loginToken":"test-token"}';

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {}

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {}

  @override
  Future<void> deleteBackupSettings(
    String backupId, {
    required bool forgetKey,
  }) async {}

  @override
  Future<void> initRepository(
    String remote,
    String path,
    String password,
  ) async {
    throw const FfiException(
      '[REPOSITORY_EXISTS, exit 1] init failed',
      code: 'REPOSITORY_EXISTS',
      exitCode: 1,
    );
  }
}

/// A chosen local folder that already holds a backup says
/// so and offers Connect with that folder filled in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('syncter-create-location');
  });

  tearDown(() async {
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  Future<void> pumpCreateSheet(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.light,
          ),
          home: const SetupScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('This device'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 240));
  }

  /// Types [path] into the folder field and lets the folder check finish.
  Future<void> chooseFolder(WidgetTester tester, String path) async {
    // The folder check reads the disk, so the text change runs in real time.
    await tester.runAsync(() async {
      await tester.enterText(find.byType(EditableText).first, path);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
  }

  /// A restic repository has a config file and a keys folder at its root.
  Future<void> makeBackupFolder(Directory dir) async {
    await File('${dir.path}/config').writeAsString('{}');
    await Directory('${dir.path}/keys').create();
  }

  testWidgets('a folder that holds a backup offers Connect instead of Create', (
    tester,
  ) async {
    await tester.runAsync(() => makeBackupFolder(folder));
    await pumpCreateSheet(tester);

    await chooseFolder(tester, folder.path);

    expect(find.text('This folder already holds a backup'), findsOneWidget);
    expect(
      find.text(
        'Connect it with its password or recovery key, or choose an empty folder.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('A new encrypted folder will be created here.'),
      findsNothing,
    );
    expect(find.text('CONNECT EXISTING BACKUP'), findsOneWidget);
    expect(find.text('CREATE'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android without file access is said in the sheet', (
    tester,
  ) async {
    final storage = FakeStorageAccess();
    await pumpCreateSheet(
      tester,
      overrides: [storageAccessServiceProvider.overrideWithValue(storage)],
    );
    await tester.tap(find.byTooltip('Choose folder'));
    await tester.pump();
    await tester.pump();

    expect(storage.requests, 1);
    expect(
      find.text('Allow file access for Syncter in Android settings.'),
      findsOneWidget,
    );
  });

  testWidgets('an empty folder keeps the normal note and Create', (
    tester,
  ) async {
    await pumpCreateSheet(tester);

    await chooseFolder(tester, folder.path);

    expect(find.text('This folder already holds a backup'), findsNothing);
    expect(
      find.text('A new encrypted folder will be created here.'),
      findsOneWidget,
    );
    expect(find.text('CREATE'), findsOneWidget);
    expect(find.text('CONNECT EXISTING BACKUP'), findsNothing);
  });

  testWidgets('choosing an empty folder after a backup brings Create back', (
    tester,
  ) async {
    await tester.runAsync(() => makeBackupFolder(folder));
    await pumpCreateSheet(tester);
    await chooseFolder(tester, folder.path);
    expect(find.text('CONNECT EXISTING BACKUP'), findsOneWidget);

    final empty = await tester.runAsync(
      () => Directory.systemTemp.createTemp('syncter-create-empty'),
    );
    addTearDown(() => empty!.delete(recursive: true));
    await chooseFolder(tester, empty!.path);

    expect(find.text('This folder already holds a backup'), findsNothing);
    expect(find.text('CREATE'), findsOneWidget);
  });

  testWidgets(
    'Connect existing backup opens Connect with the folder filled in',
    (tester) async {
      await tester.runAsync(() => makeBackupFolder(folder));
      await pumpCreateSheet(tester);
      await chooseFolder(tester, folder.path);

      await tester.tap(find.text('CONNECT EXISTING BACKUP'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.text('Create backup location'), findsNothing);
      expect(find.text('Connect backup location'), findsOneWidget);
      final field = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(field.controller.text, folder.path);
      expect(find.text('CONNECT'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Create that the engine refuses for an existing backup switches to Connect existing',
    (tester) async {
      await pumpCreateSheet(
        tester,
        overrides: [
          ffiRepositoryProvider.overrideWithValue(_ExistingBackupRepository()),
        ],
      );
      await tester.pump();
      await chooseFolder(tester, folder.path);
      expect(find.text('This folder already holds a backup'), findsNothing);

      await tester.tap(find.text('CREATE'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('This folder already holds a backup'), findsOneWidget);
      expect(find.text('CONNECT EXISTING BACKUP'), findsOneWidget);
      expect(find.text('Create backup location'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'choosing cloud storage in the sheet opens the page that connects it',
    (tester) async {
      await pumpCreateSheet(tester);

      await tester.tap(find.text('This device').last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Cloud or remote storage').last);
      await tester.pumpAndSettle();

      expect(find.text('Use cloud storage'), findsOneWidget);
      expect(find.text('SFTP'), findsOneWidget);
      expect(find.text('Create backup location'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
