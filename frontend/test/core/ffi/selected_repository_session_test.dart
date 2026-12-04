import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/selected_repository_session.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:test/test.dart';

class _FakeRepositoryConfigService implements RepositoryConfigService {
  _FakeRepositoryConfigService(this.selectedRepository);

  RepositoryConfig? selectedRepository;

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => selectedRepository;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFfiRepository implements FFIRepository {
  String? lastRemote;
  String? lastPath;
  String? lastSerializedRemoteConfig;
  int connectCallCount = 0;

  @override
  Future<FFIRepository> connectedHandle(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async {
    connectCallCount += 1;
    lastRemote = remote;
    lastPath = path;
    lastSerializedRemoteConfig = serializedRemoteConfig;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const localRepository = RepositoryConfig(
    id: 'local-repo',
    name: 'Local Repo',
    path: '/var/backups/local',
    password: 'secret',
    type: 'local',
  );

  const remoteRepository = RepositoryConfig(
    id: 'remote-repo',
    name: 'Remote Repo',
    path: 'bucket:/snapshots',
    password: 'secret',
    type: 's3',
    remoteName: 'prod-s3',
    rcloneConfig: '{"type":"s3"}',
  );

  group('SelectedRepositorySessionFacade', () {
    test('returns null when no selected repository exists', () async {
      final ffiRepository = _FakeFfiRepository();
      final configService = _FakeRepositoryConfigService(null);
      final facade = SelectedRepositorySessionFacade(
        ffiRepository,
        configService,
      );

      final session = await facade.maybeConnectSelectedRepository();

      expect(session, isNull);
      expect(ffiRepository.connectCallCount, 0);
    });

    test(
      'connects selected repository using derived remote and stored config',
      () async {
        final ffiRepository = _FakeFfiRepository();
        final configService = _FakeRepositoryConfigService(remoteRepository);
        final facade = SelectedRepositorySessionFacade(
          ffiRepository,
          configService,
        );

        final session = await facade.connectSelectedRepository(
          missingRepositoryMessage: 'missing',
        );

        expect(session.repository, remoteRepository);
        expect(session.effectiveRemote, 'prod-s3');
        expect(ffiRepository.lastRemote, 'prod-s3');
        expect(ffiRepository.lastPath, 'bucket:/snapshots');
        expect(ffiRepository.lastSerializedRemoteConfig, '{"type":"s3"}');
      },
    );

    test(
      'supports explicit repository connect with serialized config override',
      () async {
        final ffiRepository = _FakeFfiRepository();
        final configService = _FakeRepositoryConfigService(remoteRepository);
        final facade = SelectedRepositorySessionFacade(
          ffiRepository,
          configService,
        );

        final localSession = await facade.connectRepository(localRepository);
        expect(localSession.effectiveRemote, '');
        expect(ffiRepository.lastRemote, '');
        expect(ffiRepository.lastPath, '/var/backups/local');

        await facade.connectRepository(
          remoteRepository,
          serializedRemoteConfig: '{"type":"s3","token":"fresh"}',
        );

        expect(ffiRepository.lastRemote, 'prod-s3');
        expect(
          ffiRepository.lastSerializedRemoteConfig,
          '{"type":"s3","token":"fresh"}',
        );
      },
    );
  });
}
