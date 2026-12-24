import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:cross_file/cross_file.dart';
import 'package:drift/native.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/core/widgets/tone/tone_field.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/rclone_share_screen.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';

class _FakeSync extends SyncClientService {
  _FakeSync(AppDatabase db)
    : super(database: db, serverUrl: 'https://sync.syncter.app');

  @override
  Future<String?> getAuthToken() async => 'token';
}

class _SlowSharing extends SharingService {
  _SlowSharing(AppDatabase db) : super(_FakeSync(db));

  final Completer<void> gate = Completer<void>();

  @override
  Future<List<int>> newContentKey() async => List.filled(32, 7);

  @override
  Future<Uint8List> sealFile(ShareSource file, List<int> key) async {
    await gate.future;
    return Uint8List(1);
  }

  @override
  Future<String> createShare({
    required String kind,
    required String filePath,
    String recipientEmail = '',
    String wrappedKey = '',
    DateTime? expiresAt,
  }) async => 'share-1';

  @override
  Future<void> uploadShare(String id, List<int> bytes) async {}
}

base class _PickedFile extends PlatformFile {
  _PickedFile(this.name, this.bytes, {String? path}) : _path = path;

  final String? _path;

  @override
  final String name;
  final Uint8List bytes;

  @override
  Uri get uri => Uri.file(_path ?? name);

  @override
  XFile get xFile => XFile(name);

  @override
  int? lengthSync() => bytes.length;

  @override
  Future<int?> length() async => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _Picker extends FilePickerPlatform {
  _Picker(this.file);

  final PlatformFile? file;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => file == null ? const [] : [file!];
}

class _Connections extends ConnectionService {
  _Connections(super.database, {this.provider = 'r2'});

  final String provider;

  @override
  Future<List<Connection>> getAllConnections() async => [
    Connection(
      id: 'work',
      provider: provider,
      displayName: 'Work files',
      rcloneConfig: '{"type":"s3"}',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
}

class _FakeFfi implements FFIRepository {
  final Completer<Map<String, dynamic>> shareGate =
      Completer<Map<String, dynamic>>();
  bool shareCalled = false;
  String? sharedPath;

  @override
  Future<String> registerRemote(
    String name,
    Map<String, dynamic> config, {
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
  Future<Map<String, dynamic>> rclonePublicShareLink({
    required String remote,
    required String path,
    required String localPath,
    int expireSeconds = 0,
  }) {
    shareCalled = true;
    sharedPath = localPath;
    return shareGate.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Facade implements SelectedRepositorySessionFacade {
  _Facade(this.ffi);

  final FFIRepository ffi;

  @override
  Future<ConnectedSelectedRepository> connectSelectedRepository({
    required String missingRepositoryMessage,
    String missingRepositoryCode = 'NO_REPO',
    String? serializedRemoteConfig,
  }) async => ConnectedSelectedRepository(
    repository: const RepositoryConfig(
      id: 'repo-1',
      name: 'Work files',
      path: 'workfiles',
      type: 's3',
    ),
    ffiRepository: ffi,
    effectiveRemote: 'work',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

Finder _fieldInput(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) => widget is ToneField && widget.label == label,
  ),
  matching: find.byType(TextField),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late FilePickerPlatform previousPicker;

  late Directory folder;
  late File file;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('syncter-share-test-');
    file = File('${folder.path}/IMG_2041.HEIC')..writeAsBytesSync([1, 2, 3]);
    database = AppDatabase.test(NativeDatabase.memory());
    previousPicker = FilePickerPlatform.instance;
  });

  tearDown(() async {
    FilePickerPlatform.instance = previousPicker;
    await database.close();
    folder.deleteSync(recursive: true);
  });

  testWidgets('busy keeps the label and a loader', (tester) async {
    final sharing = _SlowSharing(database);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharingServiceProvider.overrideWithValue(sharing),
          engineAccountStatusProvider.overrideWith((ref) async => _signedIn),
        ],
        child: MaterialApp(
          home: ShareFileScreen(
            initialName: 'IMG_2041.HEIC',
            initialPath: file.path,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('CREATE SHARE'), findsOneWidget);
    expect(
      find.text(
        'Encrypted on this device before upload.\n'
        "The server sees only the file's name.",
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('CREATE SHARE'));
    // The size of the file is read from the disk, which takes real time.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    expect(find.text('CREATE SHARE'), findsOneWidget);
    expect(find.byType(ToneLoader), findsOneWidget);
    final shareWith = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(shareWith.onChanged, isNotNull);

    sharing.gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.textContaining('https://sync.syncter.app/api/v1/shares/share-1'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('busy keeps the label, loader and enabled-looking fields', (
    tester,
  ) async {
    final ffi = _FakeFfi();
    FilePickerPlatform.instance = _Picker(
      _PickedFile(
        'IMG_2041.HEIC',
        Uint8List.fromList([1, 2, 3]),
        path: '/photos/IMG_2041.HEIC',
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionServiceProvider.overrideWithValue(_Connections(database)),
          selectedRepositorySessionFacadeProvider.overrideWithValue(
            _Facade(ffi),
          ),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text(
        'Anyone with the link can open this file.\nIt is not encrypted.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Choose file'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    expect(find.text('IMG_2041.HEIC'), findsOneWidget);

    await tester.enterText(
      _fieldInput('Destination path'),
      'shares/IMG_2041.HEIC',
    );
    await tester.tap(find.text('CREATE LINK'));
    await tester.pump();
    for (var i = 0; i < 100 && !ffi.shareCalled; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(ffi.shareCalled, isTrue);
    expect(
      ffi.sharedPath,
      '/photos/IMG_2041.HEIC',
      reason: 'the picked file goes up as it is, without a plain copy',
    );

    expect(find.text('CREATE LINK'), findsOneWidget);
    expect(find.byType(ToneLoader), findsOneWidget);
    final destination = tester.widget<ToneField>(
      find.byWidgetPredicate(
        (widget) => widget is ToneField && widget.label == 'Destination path',
      ),
    );
    expect(destination.enabled, isTrue);
    expect(destination.readOnly, isTrue);

    ffi.shareGate.complete(const {
      'url': 'https://cdn.workfiles.r2.dev/d/8f3a2b/IMG_2041.HEIC',
      'remote_path': 'shares/IMG_2041 (2).HEIC',
      'note': 'This link ends after 7 days.',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.textContaining(
        'https://cdn.workfiles.r2.dev/d/8f3a2b/IMG_2041.HEIC',
      ),
      findsOneWidget,
    );
    expect(
      find.text('That name was taken. The file is saved as IMG_2041 (2).HEIC.'),
      findsOneWidget,
    );
    expect(find.text('This link ends after 7 days.'), findsOneWidget);
  });

  testWidgets('Google Drive links are not offered with an end date', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionServiceProvider.overrideWithValue(
            _Connections(database, provider: 'google'),
          ),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Expires in days'), findsNothing);
    expect(
      find.textContaining('Google Drive links have no end date.'),
      findsOneWidget,
    );
  });

  for (final signedIn in [false, true]) {
    testWidgets(
      signedIn
          ? 'a signed-in account shares without the sign-in prompt'
          : 'signed out, sharing asks to sign in and sends nothing',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharingServiceProvider.overrideWithValue(_SlowSharing(database)),
              engineAccountStatusProvider.overrideWith(
                (ref) async => EngineAccountStatus(
                  vaultOpen: true,
                  signedIn: signedIn,
                  email: signedIn ? 'user@example.com' : '',
                  emailVerified: true,
                  bundleOpen: true,
                  setupPending: false,
                  mfaPending: false,
                  recoveryKeyUnconfirmed: false,
                ),
              ),
            ],
            child: MaterialApp(
              home: ShareFileScreen(
                initialName: 'IMG_2041.HEIC',
                initialPath: file.path,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.text('Sign in to share'),
          signedIn ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('desktop subtitle stays on one line', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          connectionServiceProvider.overrideWithValue(_Connections(database)),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text(
        'Anyone with the link can open this file. It is not encrypted.',
      ),
      findsOneWidget,
    );
  });
}
