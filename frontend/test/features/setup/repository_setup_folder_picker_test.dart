import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/data/file_actions_service.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/location_models.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/setup/data/oauth_service.dart';

/// The folder picker lists through the engine. The login is registered from
/// the connection's stored token first, and the app sends no provider token.
void main() {
  late AppDatabase db;
  late _FakeRepository repository;
  late _FakeEngine engine;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    repository = _FakeRepository();
    engine = _FakeEngine();
    container = ProviderContainer(
      overrides: [
        oAuthServiceProvider.overrideWithValue(_NoOAuth()),
        connectionServiceProvider.overrideWithValue(ConnectionService(db)),
        ffiRepositoryProvider.overrideWithValue(repository),
        locationsServiceProvider.overrideWithValue(
          LocationsService(engine.call),
        ),
        fileActionsServiceProvider.overrideWithValue(
          FileActionsService(engine.call),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  RepositorySetupController controller() =>
      container.read(repositorySetupControllerProvider.notifier);

  test('setup registers the stored login and lists its top folders', () async {
    engine.listed = [
      _entry('Zeta', folder: true),
      _entry('notes.txt', folder: false),
      _entry('Alpha', folder: true),
    ];

    await controller().setup(connection: _connection(), password: 'pw');

    expect(repository.registered, ['c1']);
    expect(
      engine.methods,
      containsAllInOrder(['connectionId', 'listStart', 'listNext']),
    );
    expect(controller().pendingFolders.map((folder) => folder.name), [
      'Alpha',
      'Zeta',
    ]);
    final step = container.read(repositorySetupControllerProvider).requireValue;
    expect(step.step, RepoSetupStep.selectFolder);
  });

  test('a failed listing leaves the error on the setup state', () async {
    engine.listError = const LocationsException(
      'REMOTE_AUTH_EXPIRED',
      'Sign in to this storage again.',
    );

    await controller().setup(connection: _connection(), password: 'pw');

    final state = container.read(repositorySetupControllerProvider);
    expect(state.hasError, isTrue);
    expect((state.error as LocationsException).code, 'REMOTE_AUTH_EXPIRED');
    expect(controller().pendingFolders, isEmpty);
  });

  test('an empty folder name is refused before the engine is called', () async {
    await controller().setup(connection: _connection(), password: 'pw');
    engine.methods.clear();

    await controller().createFolder('   ');

    final step = container.read(repositorySetupControllerProvider).requireValue;
    expect(step.actionError, 'Folder name is required.');
    expect(engine.methods, isEmpty);
  });

  test(
    'a folder created in the picker goes to the engine with the login',
    () async {
      await controller().setup(connection: _connection(), password: 'pw');
      engine.created = _entry('Photos', folder: true);

      await controller().createFolder('Photos');

      final newFolder = engine.payloads['newFolder'];
      expect(newFolder, isNotNull);
      expect(jsonDecode(newFolder!), {'parent': 'conn:c1', 'name': 'Photos'});
    },
  );
}

Connection _connection() {
  final now = DateTime.now();
  return Connection(
    id: 'c1',
    provider: 'onedrive',
    displayName: 'OneDrive',
    rcloneConfig: jsonEncode({'type': 'onedrive', 'loginToken': 'token-1'}),
    createdAt: now,
    updatedAt: now,
  );
}

FileEntry _entry(String name, {required bool folder}) => FileEntry(
  id: 'id-$name',
  name: name,
  path: name,
  isFolder: folder,
  size: 0,
);

class _NoOAuth extends OAuthService {
  _NoOAuth() : super(_NoSyncClient());
}

class _NoSyncClient implements SyncClientService {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeRepository implements FFIRepository {
  final registered = <String>[];

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {
    registered.add(remoteName);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A stand-in for the engine's location exports.
class _FakeEngine {
  final methods = <String>[];
  final payloads = <String, String>{};
  List<FileEntry> listed = const [];
  LocationsException? listError;
  FileEntry? created;

  Future<Map<String, dynamic>> call(String method, String payload) async {
    methods.add(method);
    payloads[method] = payload;
    final Map<String, dynamic> data = switch (method) {
      'connectionId' => {'id': 'conn:c1'},
      'listStart' => {'listing_id': 'L1'},
      'listNext' => {
        'items': [
          for (final entry in listed)
            {
              'id': entry.id,
              'name': entry.name,
              'path': entry.path,
              'is_folder': entry.isFolder,
              'size': 0,
            },
        ],
        'done': true,
      },
      'newFolder' => {
        'id': created?.id ?? 'x',
        'name': created?.name ?? '',
        'path': created?.path ?? '',
        'is_folder': true,
        'size': 0,
      },
      _ => const {},
    };
    if (method == 'listNext' && listError != null) {
      return {
        'success': false,
        'code': listError!.code,
        'error': listError!.message,
      };
    }
    return {'success': true, 'exit_code': 0, 'data': data};
  }
}
