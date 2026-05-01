import '../../features/dashboard/domain/repository_config.dart';
import 'app_runtime.dart';

class RepositoryAvailability {
  final bool isAvailable;
  final String kindLabel;
  final String? reason;
  final bool deletesStoredData;

  const RepositoryAvailability._({
    required this.isAvailable,
    required this.kindLabel,
    this.reason,
    this.deletesStoredData = false,
  });

  const RepositoryAvailability.available({
    required String kindLabel,
    bool deletesStoredData = false,
  }) : this._(
         isAvailable: true,
         kindLabel: kindLabel,
         deletesStoredData: deletesStoredData,
       );

  const RepositoryAvailability.unavailable({
    required String kindLabel,
    required String reason,
    bool deletesStoredData = false,
  }) : this._(
         isAvailable: false,
         kindLabel: kindLabel,
         reason: reason,
         deletesStoredData: deletesStoredData,
       );
}

final class RepositoryCapabilities {
  RepositoryCapabilities._();

  static bool get canCreateLocalRepository =>
      AppRuntime.isNative || AppRuntime.isEmbeddedWeb;

  static bool get _supportsBrowserRemoteRepositoryOperations =>
      AppRuntime.isWeb;

  static String get localRepositoryCreationUnavailableReason {
    if (AppRuntime.isEmbeddedWeb) {
      return 'Local repositories stay machine-bound. In the embedded web build they are created and used on the machine running the Go server, so enter a filesystem path on that machine.';
    }

    return 'Local repositories are accessible only on the machine where they are created. The standalone web build can only create and use non-local backends.';
  }

  static bool get supportsMutatingRepositoryOperations =>
      AppRuntime.isNative || _supportsBrowserRemoteRepositoryOperations;

  static bool get supportsBackupAndRestore =>
      AppRuntime.isNative || AppRuntime.isStandaloneWeb;

  static bool get supportsRepositoryMaintenance =>
      AppRuntime.isNative || _supportsBrowserRemoteRepositoryOperations;

  static bool get supportsSnapshotManagement =>
      AppRuntime.isNative || _supportsBrowserRemoteRepositoryOperations;

  static bool get supportsMultiExtract =>
      AppRuntime.isNative || _supportsBrowserRemoteRepositoryOperations;

  static String get unsupportedMutationReason {
    if (AppRuntime.isEmbeddedWeb) {
      return 'Remote repositories in the web build support browser-upload backups, snapshot browsing, zip downloads, and browser-safe maintenance. Direct filesystem restores still require native access. Machine-local repositories remain bound to the server machine and use the embedded Go adapter there.';
    }

    return 'The standalone web build supports remote repository browsing, browser-upload backups, snapshot zip downloads, checks, prune, snapshot diffing, forget, retention, rewrite, and multi-file downloads. Local repositories and direct filesystem restores still require the native app.';
  }

  static bool _supportsEmbeddedLocalOperations(RepositoryConfig repository) {
    return AppRuntime.isEmbeddedWeb && repository.type == 'local';
  }

  static bool _supportsBrowserRemoteOperations(RepositoryConfig repository) {
    return AppRuntime.isWeb && repository.type != 'local';
  }

  static String kindLabelFor(RepositoryConfig repository) {
    if (repository.type == 'local') {
      return 'Local repository';
    }
    return 'Remote ${repository.type}';
  }

  static RepositoryAvailability describe(RepositoryConfig repository) {
    if (repository.type != 'local') {
      return RepositoryAvailability.available(
        kindLabel: kindLabelFor(repository),
      );
    }

    if (AppRuntime.isNative) {
      return const RepositoryAvailability.available(
        kindLabel: 'Local repository',
        deletesStoredData: true,
      );
    }

    if (AppRuntime.isEmbeddedWeb) {
      return const RepositoryAvailability.available(
        kindLabel: 'Local repository',
      );
    }

    return const RepositoryAvailability.unavailable(
      kindLabel: 'Local repository',
      reason:
          'This repository is bound to a machine filesystem. The standalone web build can only use remote backends, so open it from the native app on the machine where it was created.',
    );
  }

  static bool canUseRepository(RepositoryConfig repository) {
    return describe(repository).isAvailable;
  }

  static bool canRunBackup(RepositoryConfig repository) {
    return canUseRepository(repository) &&
        (AppRuntime.isNative ||
            _supportsEmbeddedLocalOperations(repository) ||
            _supportsBrowserRemoteOperations(repository));
  }

  static bool canRunRestore(RepositoryConfig repository) {
    return canUseRepository(repository) &&
        (AppRuntime.isNative ||
            _supportsEmbeddedLocalOperations(repository) ||
            _supportsBrowserRemoteOperations(repository));
  }

  static bool canRunPrune(RepositoryConfig repository) {
    return canUseRepository(repository) &&
        (AppRuntime.isNative ||
            _supportsBrowserRemoteOperations(repository) ||
            _supportsEmbeddedLocalOperations(repository));
  }

  static bool canManageSnapshots(RepositoryConfig repository) {
    return canUseRepository(repository) &&
        (AppRuntime.isNative ||
            _supportsBrowserRemoteOperations(repository) ||
            _supportsEmbeddedLocalOperations(repository));
  }

  static bool canExtractMultipleEntries(RepositoryConfig repository) {
    return canUseRepository(repository) &&
        (AppRuntime.isNative ||
            _supportsBrowserRemoteOperations(repository) ||
            _supportsEmbeddedLocalOperations(repository));
  }

  static RepositoryConfig? firstUsableRepository(
    Iterable<RepositoryConfig> repositories,
  ) {
    for (final repository in repositories) {
      if (canUseRepository(repository)) {
        return repository;
      }
    }
    return null;
  }
}
