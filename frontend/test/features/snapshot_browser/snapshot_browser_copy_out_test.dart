import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/transfer_journal.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/application/workspace_admin_providers.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/account/presentation/restore_approval_screens.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';
import 'package:syncter/src/features/snapshot_browser/presentation/snapshot_browser_screen.dart';

const _repository = RepositoryConfig(
  id: 'team-backup',
  name: 'Photos',
  path: '/Users/ada/Backups',
);

const _signedIn = EngineAccountStatus(
  vaultOpen: true,
  signedIn: true,
  email: 'user@example.com',
  emailVerified: true,
  bundleOpen: true,
  setupPending: false,
  mfaPending: false,
  recoveryKeyUnconfirmed: false,
);

/// One transparent pixel.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

class _ConfigService implements RepositoryConfigService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A version with some files, written to [temp] when they are taken out.
class _Engine implements FFIRepository {
  _Engine(this.temp);

  final Directory temp;
  int taxesSize = 842000;
  final selections = <({List<String> paths, String? destPath})>[];
  final extracted = <String>[];
  final thumbnails = <String>[];
  Map<String, dynamic> selectionExtras = const {};
  Completer<void>? gate;
  int progressCalls = 0;

  static Map<String, dynamic> _entry(
    String name, {
    String type = 'file',
    int size = 0,
  }) => {
    'name': name,
    'type': type,
    'size': size,
    'mtime': '2026-12-11T09:41:00Z',
    '_parent_tree_id': 'tree-1',
  };

  @override
  bool isConnectedTo(String remote, String path) => true;

  @override
  Future<void> prepareRepository(String password) async {}

  @override
  Future<DirectoryEntriesResult> listDir(
    String snapshotID,
    String browseDir,
    String password,
  ) async => DirectoryEntriesResult(
    treeId: 'tree:$browseDir',
    entries: switch (browseDir) {
      '/' => [_entry('Photos', type: 'dir')],
      '/Photos' => [
        _entry('2026', type: 'dir'),
        _entry('IMG_1.png', size: 900),
        _entry('IMG_2.png', size: 900),
        _entry('Taxes.pdf', size: taxesSize),
        _entry('Notes.txt', size: 12),
      ],
      '/Photos/2026' => [_entry('IMG_1.png', size: 700)],
      _ => const [],
    },
  );

  @override
  Future<String> extractFile(
    String snapshotID,
    String filePath,
    String password,
  ) async {
    thumbnails.add(filePath);
    throw Exception('no picture');
  }

  @override
  Future<String> extractFileWithProgress({
    required String snapshotId,
    required String filePath,
    required String backupId,
    String? parentTreeId,
  }) async {
    extracted.add(filePath);
    await gate?.future;
    final file = File(p.join(temp.path, 'one', p.basename(filePath)))
      ..createSync(recursive: true)
      ..writeAsBytesSync(_png);
    return file.path;
  }

  @override
  Future<Map<String, dynamic>> extractSelection({
    required String snapshotId,
    required List<String> paths,
    required String backupId,
    String? destPath,
  }) async {
    selections.add((paths: paths, destPath: destPath));
    final folder = destPath ?? p.join(temp.path, 'selection-1');
    for (final path in paths) {
      final name = p.extension(path).isEmpty ? '$path/IMG_1.png' : path;
      File('$folder$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('from the backup');
    }
    return {
      'dest_path': folder,
      'local_path': folder,
      'file_count': paths.length,
      'files_written': paths.length,
      ...selectionExtras,
    };
  }

  @override
  Future<Map<String, dynamic>> getExtractProgress() async {
    progressCalls++;
    return {'active': true, 'files_total': 1};
  }

  @override
  Future<bool> cancelOperation(String kind) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory picked;
  late _Engine engine;
  String? pickedFolder;
  var pickerCalls = 0;
  final opened = <String>[];

  setUp(() {
    temp = Directory.systemTemp.createTempSync('syncter-out-test-');
    picked = Directory(p.join(temp.path, 'Documents'))..createSync();
    engine = _Engine(temp);
    pickedFolder = picked.path;
    pickerCalls = 0;
    opened.clear();
    const channel = MethodChannel('open_file');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      opened.add((call.arguments as Map)['file_path'] as String);
      return '{"type":0,"message":"done"}';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  tearDown(() => temp.deleteSync(recursive: true));

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    bool team = false,
    Size size = const Size(390, 844),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final database = AppDatabase.test(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        ffiRepositoryProvider.overrideWithValue(engine),
        repositoryConfigServiceProvider.overrideWithValue(_ConfigService()),
        downloadFolderPickerProvider.overrideWithValue(() async {
          pickerCalls++;
          return pickedFolder;
        }),
        engineAccountStatusProvider.overrideWith((ref) async => _signedIn),
        backupWorkspaceIdProvider.overrideWith(
          (ref, backupId) async => team ? 'ws-1' : '',
        ),
        engineAccountProvider.overrideWith(
          (ref) => EngineAccount(
            serverUrl: () async => 'https://server.test',
            platform: 'macos',
            call: (export, input) async => {
              'success': true,
              'data': {
                'required': true,
                'approvers': [
                  {'userId': 'u-1', 'email': 'approver@example.test'},
                ],
              },
            },
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: SnapshotBrowserScreen(
            snapshotID: 'snap-1',
            snapshotLabel: 'Fri, Dec 11, 6:12 PM',
            repository: _repository,
            consumerMode: true,
            headerSubtitle: 'Photos · Latest version',
            changeVersionLabel: 'Change version',
            onChangeVersion: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    return container;
  }

  /// Lets file work finish, which takes real time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  /// A busy computer needs more time than [settle] gives.
  Future<void> appears(WidgetTester tester, String text) async {
    for (var i = 0; i < 60 && find.text(text).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(find.text(text), findsOneWidget);
  }

  Future<void> download(WidgetTester tester, List<String> names) async {
    await tester.longPress(find.text(names.first));
    await tester.pumpAndSettle();
    for (final name in names.skip(1)) {
      await tester.tap(find.text(name));
      await tester.pump();
    }
    await tester.tap(find.text('DOWNLOAD'));
    await settle(tester);
  }

  Future<void> leaveApproval(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, String name, String action) async {
    await tester.tap(find.byTooltip('More actions for $name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await settle(tester);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 7));
  }

  testWidgets('a computer saves into the picked folder and names it', (
    tester,
  ) async {
    File(p.join(picked.path, 'Taxes.pdf')).writeAsStringSync('mine');
    await pump(tester);
    await download(tester, ['Taxes.pdf', 'Notes.txt']);

    expect(pickerCalls, 1);
    expect(p.dirname(engine.selections.single.destPath!), picked.path);
    await appears(tester, '2 files saved to Documents');
    expect(picked.listSync().map((entry) => p.basename(entry.path)).toSet(), {
      'Taxes.pdf',
      'Taxes (2).pdf',
      'Notes.txt',
    }, reason: 'nothing else is left, and the own file stays');
    expect(File(p.join(picked.path, 'Taxes.pdf')).readAsStringSync(), 'mine');
    await end(tester);
  }, variant: _mac);

  testWidgets('files that could not be read are named', (tester) async {
    engine.selectionExtras = const {
      'status': 'incomplete',
      'failed_count': 1,
      'failed_files': [
        {'path': '/Photos/Notes.txt', 'reason': 'damaged'},
      ],
    };
    await pump(tester);
    await download(tester, ['Taxes.pdf', 'Notes.txt']);
    await appears(tester, '1 of 2 files could not be saved');
    await appears(tester, 'Missing: Notes.txt');
    await end(tester);
  }, variant: _mac);

  testWidgets('closing the folder dialog asks for no approval', (tester) async {
    pickedFolder = null;
    await pump(tester, team: true);
    await download(tester, ['Taxes.pdf']);
    expect(find.byType(RestoreApprovalScreen), findsNothing);
    expect(engine.selections, isEmpty);
    await appears(tester, 'DOWNLOAD');
    await end(tester);
  }, variant: _mac);

  testWidgets('a team backup asks once the folder is known', (tester) async {
    await pump(tester, team: true);
    await download(tester, ['Taxes.pdf']);
    expect(pickerCalls, 1);
    expect(find.byType(RestoreApprovalScreen), findsOneWidget);
    await leaveApproval(tester);
    expect(engine.selections, isEmpty);
    expect(picked.listSync(), isEmpty);
    await end(tester);
  }, variant: _mac);

  testWidgets('a running transfer is said before the approval', (tester) async {
    final container = await pump(tester, team: true);
    await tester.longPress(find.text('Taxes.pdf'));
    await tester.pumpAndSettle();
    container.read(extractProgressControllerProvider.notifier).startPolling();
    await tester.tap(find.text('DOWNLOAD'));
    await settle(tester);
    expect(pickerCalls, 0);
    expect(find.byType(RestoreApprovalScreen), findsNothing);
    expect(engine.selections, isEmpty);
    container.read(extractProgressControllerProvider.notifier).stopPolling();
    await end(tester);
  }, variant: _mac);

  // Cancel stops every one of them in the engine, so a second one does not start.
  testWidgets('a file is not opened or shared while a download runs', (
    tester,
  ) async {
    final container = await pump(tester);
    final progress = container.read(extractProgressControllerProvider.notifier)
      ..startPolling();
    await tester.tap(find.text('Taxes.pdf'));
    await settle(tester);
    expect(engine.extracted, isEmpty);
    expect(opened, isEmpty);
    expect(progress.isBusy, isTrue, reason: 'the download goes on');
    expect(find.text(uiErrorMessage(transferBusy)), findsOneWidget);

    progress.stopPolling();
    await tester.tap(find.text('Taxes.pdf'));
    await settle(tester);
    expect(opened, hasLength(1));
    await end(tester);
  });

  testWidgets('a phone refuses a download too large for its dialog', (
    tester,
  ) async {
    engine.taxesSize = 300 << 20;
    await pump(tester);
    await download(tester, ['Taxes.pdf']);
    expect(engine.selections, isEmpty);
    expect(
      find.text(
        'Too large to save at once. Choose fewer files, or recover this '
        'version to a folder.',
      ),
      findsOneWidget,
    );
    await end(tester);
  });

  testWidgets('Open hands a team file to another app only after approval', (
    tester,
  ) async {
    await pump(tester, team: true);
    await tester.tap(find.text('Taxes.pdf'));
    await settle(tester);
    expect(engine.extracted, ['/Photos/Taxes.pdf'], reason: 'read first');
    expect(find.byType(RestoreApprovalScreen), findsOneWidget);
    await leaveApproval(tester);
    expect(opened, isEmpty);
    await end(tester);
  });

  testWidgets('Open needs no approval in a personal backup', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Taxes.pdf'));
    await settle(tester);
    expect(opened, hasLength(1));
    await end(tester);
  });

  testWidgets('a picture previews freely, and its Share asks', (tester) async {
    await pump(tester, team: true);
    await tester.tap(find.text('IMG_1.png'));
    await settle(tester);
    expect(find.byType(RestoreApprovalScreen), findsNothing);
    await tester.tap(find.byTooltip('Share'));
    await settle(tester);
    expect(find.byType(RestoreApprovalScreen), findsOneWidget);
    await leaveApproval(tester);
    expect(find.byType(ShareFileScreen), findsNothing);
    await end(tester);
  });

  testWidgets('Share folder sends the folder as one ZIP', (tester) async {
    await pump(tester);
    await choose(tester, '2026', 'Share folder');
    // Another isolate packs the ZIP.
    for (
      var i = 0;
      i < 100 && find.byType(ShareFileScreen).evaluate().isEmpty;
      i++
    ) {
      await settle(tester);
    }
    expect(engine.extracted, isEmpty, reason: 'that call takes files only');
    expect(engine.selections.single.paths, ['/Photos/2026']);
    final screen = tester.widget<ShareFileScreen>(find.byType(ShareFileScreen));
    expect(screen.initialName, '2026.zip');
    final zip = File(screen.initialPath!);
    expect(zip.existsSync(), isTrue);
    expect(
      Directory(p.join(temp.path, 'selection-1')).existsSync(),
      isFalse,
      reason: 'the plain folder is gone once it is packed',
    );

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    expect(zip.existsSync(), isFalse, reason: 'and so is the ZIP');
    await end(tester);
  });

  testWidgets('Select all takes only the files the search shows', (
    tester,
  ) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField).first, 'taxes');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.longPress(find.text('Taxes.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD'));
    await settle(tester);
    expect(engine.selections.single.paths, ['/Photos/Taxes.pdf']);
    await end(tester);
  });

  testWidgets('a picture in another column is read from its own folder', (
    tester,
  ) async {
    await pump(tester, size: const Size(1440, 900));
    await tester.tap(find.text('2026'));
    await settle(tester);
    await tester.tap(find.text('Columns'));
    await settle(tester);
    expect(engine.thumbnails.toSet(), {
      '/Photos/IMG_1.png',
      '/Photos/IMG_2.png',
      '/Photos/2026/IMG_1.png',
    });
    await end(tester);
  }, variant: _mac);

  testWidgets('leaving while a file opens ends quietly', (tester) async {
    engine.gate = Completer<void>();
    final container = await pump(tester);
    await tester.tap(find.text('Taxes.pdf'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Text('Backup')),
      ),
    );
    engine.gate!.complete();
    await settle(tester);
    expect(tester.takeException(), isNull);
    final calls = engine.progressCalls;
    await tester.pump(const Duration(seconds: 2));
    expect(engine.progressCalls, calls, reason: 'nothing keeps asking');
    expect(
      container.read(extractProgressControllerProvider.notifier).isBusy,
      isFalse,
    );
    expect(opened, isEmpty);
    await end(tester);
  });
}
