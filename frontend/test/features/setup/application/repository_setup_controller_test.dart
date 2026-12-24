import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' show AppDatabase;
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/features/account/application/workspace_providers.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/job_results.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';
import 'package:syncter/src/features/setup/data/engine_cloud_folders.dart';
import 'package:syncter/src/features/setup/domain/cloud_folder.dart';

import '../fake_backup_engine.dart';

class _Folders extends Fake implements EngineCloudFolders {
  Completer<void>? hold;

  @override
  Future<List<CloudFolder>> listFolders(String remoteName) async {
    await hold?.future;
    return const [CloudFolder(id: 'f1', name: 'Backups', path: 'Backups')];
  }
}

class _Space extends ActiveSpace {
  _Space(this.space);

  final String space;

  @override
  String build() => space;
}

const _exists = FfiException('init failed', code: 'REPOSITORY_EXISTS');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  FlutterSecureStorage.setMockInitialValues({});

  late AppDatabase db;
  late RepositoryConfigService backups;
  late FakeBackupEngine engine;
  late _Folders folders;
  late ProviderContainer container;
  late ProviderSubscription<AsyncValue<RepoSetupProgressState>> screen;

  void open({String space = ''}) {
    container = ProviderContainer(
      overrides: [
        ffiRepositoryProvider.overrideWithValue(engine),
        repositoryConfigServiceProvider.overrideWithValue(backups),
        engineCloudFoldersProvider.overrideWithValue(folders),
        activeSpaceProvider.overrideWith(() => _Space(space)),
      ],
    );
    screen = container.listen(repositorySetupControllerProvider, (_, _) {});
  }

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    backups = RepositoryConfigService(db);
    engine = FakeBackupEngine();
    folders = _Folders();
    open();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  RepositorySetupController controller() =>
      container.read(repositorySetupControllerProvider.notifier);
  RepoSetupProgressState state() =>
      container.read(repositorySetupControllerProvider).requireValue;

  Connection storage(String provider) => Connection(
    id: 'c1',
    provider: provider,
    displayName: 'Work storage',
    rcloneConfig: '{"type":"$provider","loginToken":"login-c1"}',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<RepositoryConfig?> connect(String password) =>
      controller().createFromConnection(
        connection: storage('s3'),
        path: 'bucket/photos',
        password: password,
        connectExisting: true,
      );

  test('a new backup is saved under a name a person can read', () async {
    final photos = await controller().createFromConnection(
      connection: storage('s3'),
      path: 'bucket/photos',
    );
    final suggested = await controller().createFromConnection(
      connection: storage('s3'),
      path: 'bucket/restic-backups',
    );

    expect(photos!.name, 'photos');
    expect(suggested!.name, 'Work storage');
    expect(engine.settings[photos.id]?['name'], 'photos');
    expect((await backups.getRepositories()).map((row) => row.id), {
      photos.id,
      suggested.id,
    });
    expect(state().step, RepoSetupStep.done);
  });

  test('a backup that cannot be created leaves no settings behind', () async {
    engine.initError = const FfiException('no route to host');

    await expectLater(
      controller().createFromConnection(
        connection: storage('s3'),
        path: 'bucket/photos',
      ),
      throwsA(isA<FfiException>()),
    );

    expect(engine.settings, isEmpty);
    expect(await backups.getRepositories(), isEmpty);
    // The form is back, not a progress page that never ends.
    expect(state().step, RepoSetupStep.idle);
  });

  test('Cancel before the backup is written creates nothing', () async {
    engine.holdLogin = Completer();
    final creating = controller().createFromConnection(
      connection: storage('s3'),
      path: 'bucket/photos',
    );
    await pumpEventQueue();

    expect(controller().cancel(), isFalse);
    engine.holdLogin!.complete();

    expect(await creating, isNull);
    expect(engine.created, isEmpty);
    expect(engine.settings, isEmpty);
    expect(await backups.getRepositories(), isEmpty);
    expect(state().step, RepoSetupStep.idle);
  });

  test('a backup already being written is finished and saved, also after '
      'Cancel and with the page gone', () async {
    engine.holdInit = Completer();
    final jobs = container.listen(activityJobsProvider, (_, _) {});
    final creating = controller().createFromConnection(
      connection: storage('s3'),
      path: 'bucket/photos',
    );
    await pumpEventQueue();

    expect(controller().cancel(), isTrue);
    screen.close();
    await pumpEventQueue();
    expect(jobs.read(), hasLength(1));
    engine.holdInit!.complete();
    await creating;

    final saved = (await backups.getRepositories()).single;
    expect(saved.connectionId, 'c1');
    expect(engine.settings.keys, [saved.id]);
    expect(jobs.read(), isEmpty);
  });

  test('a backup that fails after Cancel is reported', () async {
    engine.holdInit = Completer();
    engine.initError = const FfiException('no route to host');
    final results = container.listen(jobResultsProvider, (_, _) {});
    final creating = controller().createFromConnection(
      connection: storage('s3'),
      path: 'bucket/photos',
    );
    await pumpEventQueue();
    expect(controller().cancel(), isTrue);
    engine.holdInit!.complete();
    await creating;
    expect(results.read(), 1);
  });

  test('Cancel while the folders load does not show them later', () async {
    folders.hold = Completer();
    final loading = controller().setup(connection: storage('google'));
    await pumpEventQueue();

    controller().cancel();
    folders.hold!.complete();
    await loading;

    expect(state().step, RepoSetupStep.idle);
  });

  test('a chosen folder that holds a backup offers to connect it', () async {
    engine.initError = _exists;
    await controller().setup(connection: storage('google'), path: 'photos');

    await controller().selectFolder('Backups');

    expect(state().step, RepoSetupStep.idle);
    expect(state().holdsBackupAt, 'Backups/photos');
    expect(engine.settings, isEmpty);
  });

  test('a folder that fails says so in the picker', () async {
    engine.initError = const FfiException('no route to host');
    await controller().setup(connection: storage('google'), path: 'photos');

    await controller().selectFolder('Backups');

    expect(state().step, RepoSetupStep.selectFolder);
    expect(state().isBusy, isFalse);
    expect(
      state().actionError,
      'Could not reach the service. Check your connection and try again.',
    );
  });

  group('connecting an existing backup', () {
    test('keeps the key in the workspace that is shown', () async {
      container.dispose();
      open(space: 'ws-1');

      final saved = await connect('secret');

      expect(engine.keys[saved!.id], (secret: 'secret', workspaceId: 'ws-1'));
      expect(engine.settings[saved.id]?['workspaceId'], 'ws-1');
    });

    test('that is already listed keeps its row and gives it the key', () async {
      final listed = RepositoryConfig(
        id: 'old',
        name: 'Holiday photos',
        path: 'bucket/photos',
        type: 'rclone',
        remoteName: 'c1',
        defaultCompression: 'max',
      );
      await backups.addRepository(listed);

      final saved = await connect('secret');

      expect(saved!.id, 'old');
      expect(engine.keys.keys, ['old']);
      final row = (await backups.getRepositories()).single;
      expect(row.name, 'Holiday photos');
      expect(row.defaultCompression, 'max');
    });

    test('with a wrong password changes nothing', () async {
      await backups.addRepository(
        const RepositoryConfig(
          id: 'old',
          name: 'Holiday photos',
          path: 'bucket/photos',
          type: 'rclone',
          remoteName: 'c1',
        ),
      );
      engine.keys['old'] = (secret: 'right', workspaceId: '');
      engine.checkError = const FfiException('bad', code: 'WRONG_PASSWORD');

      await expectLater(connect('wrong'), throwsA(isA<FfiException>()));

      expect(engine.keys, {'old': (secret: 'right', workspaceId: '')});
      expect((await backups.getRepositories()).single.id, 'old');
    });

    test('that is cancelled forgets the typed key', () async {
      engine.holdCheck = Completer();
      final connecting = connect('secret');
      await pumpEventQueue();

      expect(controller().cancel(), isFalse);
      engine.holdCheck!.complete();

      expect(await connecting, isNull);
      expect(engine.keys, isEmpty);
      expect(engine.settings, isEmpty);
      expect(await backups.getRepositories(), isEmpty);
    });

    test('whose settings are refused is not added', () async {
      engine.settingsError = const FfiException(
        'refused',
        code: 'permission_denied',
      );

      await expectLater(connect('secret'), throwsA(isA<FfiException>()));

      expect(engine.keys, isEmpty);
      expect(await backups.getRepositories(), isEmpty);
    });
  });
}
