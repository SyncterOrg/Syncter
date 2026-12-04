import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dashboard/data/repository_config_service.dart';
import '../../features/dashboard/domain/repository_config.dart';
import 'repository.dart';

final selectedRepositorySessionFacadeProvider =
    Provider<SelectedRepositorySessionFacade>((ref) {
      return SelectedRepositorySessionFacade(
        ref.read(ffiRepositoryProvider),
        ref.read(repositoryConfigServiceProvider),
      );
    });

class ConnectedSelectedRepository {
  final RepositoryConfig repository;
  final FFIRepository ffiRepository;
  final String effectiveRemote;

  const ConnectedSelectedRepository({
    required this.repository,
    required this.ffiRepository,
    required this.effectiveRemote,
  });
}

/// Shared application facade for turning a selected or explicit repository
/// into an active connected repository session.
///
/// This keeps effective-remote derivation and stored-config connection behavior
/// in one place so UI flows, background jobs, and setup/reconnect flows do not
/// re-implement it independently.
class SelectedRepositorySessionFacade {
  final FFIRepository _ffiRepository;
  final RepositoryConfigService _repositoryConfigService;

  const SelectedRepositorySessionFacade(
    this._ffiRepository,
    this._repositoryConfigService,
  );

  static String effectiveRemoteForRepository(RepositoryConfig repository) {
    if (repository.remoteName.isNotEmpty) {
      return repository.remoteName;
    }
    return repository.type == 'local' ? '' : repository.type;
  }

  Future<ConnectedSelectedRepository?> maybeConnectSelectedRepository() async {
    final repository = await _repositoryConfigService.getSelectedRepository();
    return maybeConnectRepository(repository);
  }

  Future<ConnectedSelectedRepository> connectSelectedRepository({
    required String missingRepositoryMessage,
    String missingRepositoryCode = 'NO_REPO',
    String? serializedRemoteConfig,
  }) async {
    final repository = await _repositoryConfigService.getSelectedRepository();
    if (repository == null) {
      throw FfiException(missingRepositoryMessage, code: missingRepositoryCode);
    }
    return connectRepository(
      repository,
      serializedRemoteConfig: serializedRemoteConfig,
    );
  }

  Future<ConnectedSelectedRepository?> maybeConnectRepository(
    RepositoryConfig? repository, {
    String? serializedRemoteConfig,
  }) async {
    if (repository == null) {
      return null;
    }
    return _connect(repository, serializedRemoteConfig: serializedRemoteConfig);
  }

  Future<ConnectedSelectedRepository> connectRepository(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) {
    return _connect(repository, serializedRemoteConfig: serializedRemoteConfig);
  }

  String effectiveRemoteFor(RepositoryConfig repository) {
    return effectiveRemoteForRepository(repository);
  }

  Future<ConnectedSelectedRepository> _connect(
    RepositoryConfig repository, {
    String? serializedRemoteConfig,
  }) async {
    final effectiveRemote = effectiveRemoteFor(repository);
    // Setup and OAuth reconnect flows can pass a just-generated config that has
    // not been persisted to the repository record yet.
    // A handle bound to this repository: other screens connecting their own
    // in the meantime cannot redirect this session's calls.
    final handle = await _ffiRepository.connectedHandle(
      effectiveRemote,
      repository.path,
      serializedRemoteConfig: serializedRemoteConfig ?? repository.rcloneConfig,
    );
    return ConnectedSelectedRepository(
      repository: repository,
      ffiRepository: handle,
      effectiveRemote: effectiveRemote,
    );
  }
}
