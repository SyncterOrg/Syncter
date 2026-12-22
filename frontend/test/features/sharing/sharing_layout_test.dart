import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/features/account/application/account_status_provider.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';
import 'package:syncter/src/features/sharing/presentation/rclone_share_screen.dart';
import 'package:syncter/src/features/sharing/presentation/share_file_screen.dart';
import 'package:syncter/src/features/sharing/presentation/shares_screen.dart';

class _FakeSync extends SyncClientService {
  _FakeSync(AppDatabase db, {this.token = 'token'})
    : super(database: db, serverUrl: 'https://sync.syncter.app');
  final String? token;

  @override
  Future<String?> getAuthToken() async => token;
}

class _FakeSharing extends SharingService {
  _FakeSharing(AppDatabase db, {this.rows = const [], String? token = 'token'})
    : super(_FakeSync(db, token: token));

  final List<Map<String, dynamic>> rows;

  @override
  Future<void> publishIdentity() async {}

  @override
  Future<List<Map<String, dynamic>>> listShares() async => rows;

  @override
  Future<List<int>> newContentKey() async => List.filled(32, 7);

  @override
  Future<Uint8List> sealFile(ShareSource file, List<int> key) async =>
      Uint8List(1);

  @override
  Future<List<String>> fetchRecipientKeys(String email) async => ['key'];

  @override
  Future<String> wrapForRecipient(
    List<int> contentKey,
    List<String> recipientKeys,
  ) async => 'wrapped-key';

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

class _Connections extends ConnectionService {
  _Connections(super.database);

  @override
  Future<List<Connection>> getAllConnections() async => [
    Connection(
      id: 'work',
      provider: 'r2',
      displayName: 'Work files',
      rcloneConfig: '{"type":"s3"}',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    ),
  ];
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

/// The size of the file is read from the disk, which takes real time.
Future<void> createShare(WidgetTester tester) async {
  await tester.tap(find.text('CREATE SHARE'));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void setNarrowLargeText(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  late Directory folder;
  late File file;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('syncter-share-test-');
    file = File('${folder.path}/IMG_2041.HEIC')..writeAsBytesSync([1, 2, 3]);
  });

  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('sharing screens fit 320px at 1.3x text scale', (tester) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    setNarrowLargeText(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharingServiceProvider.overrideWithValue(
            _FakeSharing(
              database,
              rows: const [
                {
                  'id': 's1',
                  'file_path': 'Photos/2026/IMG_2041.HEIC',
                  'kind': 'public',
                  'revoked_at': null,
                  'owner': true,
                  'ready': true,
                },
                {
                  'id': 's2',
                  'file_path': 'Projects.zip',
                  'kind': 'account',
                  'revoked_at': null,
                  'owner': false,
                  'ready': true,
                },
              ],
            ),
          ),
        ],
        child: const MaterialApp(home: SharesScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('OPEN LINK'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharingServiceProvider.overrideWithValue(
            _FakeSharing(database, token: 'token'),
          ),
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
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharingServiceProvider.overrideWithValue(
            _FakeSharing(database, token: null),
          ),
        ],
        child: const MaterialApp(home: ShareFileScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          connectionServiceProvider.overrideWithValue(_Connections(database)),
        ],
        child: const MaterialApp(home: RcloneShareScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('CREATE LINK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE LINK'));
    await tester.pump();
    expect(find.text('Choose a file, connection and path.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('share results show a copyable link or the Shared card', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharingServiceProvider.overrideWithValue(
            _FakeSharing(database, token: 'token'),
          ),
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

    await createShare(tester);
    expect(
      find.textContaining(
        'https://sync.syncter.app/api/v1/shares/share-1/download#key=',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Copy link'), findsOneWidget);

    await tester.tap(find.text('Anyone with the link'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Syncter account').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'sam@example.com');
    await createShare(tester);
    expect(find.text('Shared'), findsOneWidget);
    expect(find.text('With sam@example.com'), findsOneWidget);
    semantics.dispose();
  });
}
