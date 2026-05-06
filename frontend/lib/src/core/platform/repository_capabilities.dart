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

class LocalRepositoryCreationSupport {
  final bool isAvailable;
  final String supportedBackendsSummary;
  final String? unavailableReason;
  final bool supportsFolderPicker;
  final String? localPathHelper;

  const LocalRepositoryCreationSupport({
    required this.isAvailable,
    required this.supportedBackendsSummary,
    this.unavailableReason,
    this.supportsFolderPicker = false,
    this.localPathHelper,
  });
}

class RestoreUiCapabilities {
  final bool usesBrowserDownloadMode;
  final bool supportsDirectBrowserRestore;
  final bool supportsNativeZipExport;
  final String destinationFieldHelperText;
  final String browserRestoreSummary;

  const RestoreUiCapabilities({
    required this.usesBrowserDownloadMode,
    required this.supportsDirectBrowserRestore,
    required this.supportsNativeZipExport,
    required this.destinationFieldHelperText,
    required this.browserRestoreSummary,
  });

  bool get isBrowserDownloadOnly =>
      usesBrowserDownloadMode && !supportsDirectBrowserRestore;
}

class BackupUiCapabilities {
  final bool usesBrowserUploadMode;
  final String excludeFolderUnavailableReason;

  const BackupUiCapabilities({
    required this.usesBrowserUploadMode,
    required this.excludeFolderUnavailableReason,
  });
}

class RepositoryActionSupport {
  final bool isAvailable;
  final String? unavailableReason;

  const RepositoryActionSupport._({
    required this.isAvailable,
    this.unavailableReason,
  });

  const RepositoryActionSupport.available()
    : this._(isAvailable: true, unavailableReason: null);

  const RepositoryActionSupport.unavailable(String reason)
    : this._(isAvailable: false, unavailableReason: reason);
}

class RepositoryOperationCapabilities {
  final RepositoryAvailability availability;
  final RepositoryActionSupport backup;
  final RepositoryActionSupport restore;
  final RepositoryActionSupport prune;
  final RepositoryActionSupport manageSnapshots;
  final RepositoryActionSupport multiExtract;

  const RepositoryOperationCapabilities({
    required this.availability,
    required this.backup,
    required this.restore,
    required this.prune,
    required this.manageSnapshots,
    required this.multiExtract,
  });
}

/// Central runtime-policy layer for repository availability and UI behavior.
///
/// Screens should ask this class for capability decisions instead of branching
/// directly on [AppRuntime], so native, standalone web, and embedded web stay
/// aligned as their behavior evolves.
final class RepositoryCapabilities {
  RepositoryCapabilities._();

  static bool get canCreateLocalRepository =>
      AppRuntime.profile.supportsLocalRepositoryCreation;

  static bool get _supportsBrowserRemoteRepositoryOperations =>
      AppRuntime.profile.supportsBrowserRemoteRepositoryOperations;

  static LocalRepositoryCreationSupport get localRepositoryCreationSupport =>
      localRepositoryCreationSupportForProfile(AppRuntime.profile);

  static LocalRepositoryCreationSupport
  localRepositoryCreationSupportForProfile(AppRuntimeProfile runtime) {
    return LocalRepositoryCreationSupport(
      isAvailable: runtime.supportsLocalRepositoryCreation,
      supportedBackendsSummary: runtime.supportsLocalRepositoryCreation
          ? 'Local path, S3, B2, SFTP, SMB, WebDAV'
          : 'S3, B2, SFTP, SMB, WebDAV',
      unavailableReason: runtime.supportsLocalRepositoryCreation
          ? null
          : localRepositoryCreationUnavailableReason,
      supportsFolderPicker: runtime.supportsNativeFolderSelection,
      localPathHelper: runtime.isEmbeddedWeb
          ? 'Enter a filesystem path on the machine running the embedded server. Folder picking is only available in the native app.'
          : null,
    );
  }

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

  static RepositoryOperationCapabilities operationsFor(
    RepositoryConfig repository,
  ) => operationsForProfile(repository, AppRuntime.profile);

  static RepositoryOperationCapabilities operationsForProfile(
    RepositoryConfig repository,
    AppRuntimeProfile runtime,
  ) {
    final availability = describeForProfile(repository, runtime);
    if (!availability.isAvailable) {
      final reason =
          availability.reason ??
          'This repository is unavailable in the current app variant.';
      const unavailable = RepositoryActionSupport.unavailable;
      return RepositoryOperationCapabilities(
        availability: availability,
        backup: unavailable(reason),
        restore: unavailable(reason),
        prune: unavailable(reason),
        manageSnapshots: unavailable(reason),
        multiExtract: unavailable(reason),
      );
    }

    RepositoryActionSupport support(bool isAvailable) {
      return isAvailable
          ? const RepositoryActionSupport.available()
          : RepositoryActionSupport.unavailable(unsupportedMutationReason);
    }

    final canRunOnCurrentRuntime =
        runtime.isNative ||
        _supportsBrowserRemoteOperationsForProfile(repository, runtime) ||
        _supportsEmbeddedLocalOperationsForProfile(repository, runtime);

    return RepositoryOperationCapabilities(
      availability: availability,
      backup: support(canRunOnCurrentRuntime),
      restore: support(canRunOnCurrentRuntime),
      prune: support(canRunOnCurrentRuntime),
      manageSnapshots: support(canRunOnCurrentRuntime),
      multiExtract: support(canRunOnCurrentRuntime),
    );
  }

  static BackupUiCapabilities backupUiFor(RepositoryConfig? repository) =>
      backupUiForProfile(repository, AppRuntime.profile);

  static BackupUiCapabilities backupUiForProfile(
    RepositoryConfig? repository,
    AppRuntimeProfile runtime,
  ) {
    // The backup screen can render before the active repository is resolved.
    // In standalone web, default to the browser-upload flow until a local
    // repository is known explicitly.
    final usesBrowserUploadMode =
        runtime.isStandaloneWeb &&
        (repository == null || repository.type != 'local');

    return BackupUiCapabilities(
      usesBrowserUploadMode: usesBrowserUploadMode,
      excludeFolderUnavailableReason:
          'Folder picking is not available in the standalone web build. Use file selection or the native app for folder-based backups.',
    );
  }

  static RestoreUiCapabilities restoreUiFor(RepositoryConfig? repository) =>
      restoreUiForProfile(repository, AppRuntime.profile);

  static RestoreUiCapabilities restoreUiForProfile(
    RepositoryConfig? repository,
    AppRuntimeProfile runtime,
  ) {
    final isRemoteRepository = repository != null && repository.type != 'local';
    final usesBrowserDownloadMode = runtime.isWeb && isRemoteRepository;
    final supportsDirectBrowserRestore =
        runtime.supportsBrowserFolderRestore && isRemoteRepository;
    final supportsNativeZipExport = runtime.supportsNativeZipExport;

    return RestoreUiCapabilities(
      usesBrowserDownloadMode: usesBrowserDownloadMode,
      supportsDirectBrowserRestore: supportsDirectBrowserRestore,
      supportsNativeZipExport: supportsNativeZipExport,
      destinationFieldHelperText: supportsNativeZipExport
          ? 'Use the picker above for folders, or type a destination path here. Native ZIP export writes the archive into this folder.'
          : 'Use the picker above for folders, or type a destination path here.',
      browserRestoreSummary: supportsDirectBrowserRestore
          ? 'Download the full snapshot as a ZIP, or browse individual files in the browser. Direct restore to a chosen folder is available below.'
          : 'Remote web restores download snapshot content instead of writing to a local path. Full snapshot archives are prepared in Wasm in the browser, and selective downloads stay available through the snapshot browser.',
    );
  }

  static String get unsupportedMutationReason =>
      unsupportedMutationReasonForProfile(AppRuntime.profile);

  static String unsupportedMutationReasonForProfile(AppRuntimeProfile runtime) {
    if (runtime.isEmbeddedWeb) {
      return 'Remote repositories in the web build support browser-upload backups, snapshot browsing, zip downloads, and browser-safe maintenance. Direct filesystem restores still require native access. Machine-local repositories remain bound to the server machine and use the embedded Go adapter there.';
    }

    if (runtime.supportsBrowserFolderRestore) {
      return 'The standalone web build supports remote repository browsing, browser-upload backups, direct folder restores, snapshot zip downloads, checks, prune, snapshot diffing, forget, retention, rewrite, and multi-file downloads. Local repositories still require the native app.';
    }

    return 'The standalone web build supports remote repository browsing, browser-upload backups, snapshot zip downloads, checks, prune, snapshot diffing, forget, retention, rewrite, and multi-file downloads. Local repositories and direct filesystem restores still require the native app.';
  }

  static bool _supportsEmbeddedLocalOperationsForProfile(
    RepositoryConfig repository,
    AppRuntimeProfile runtime,
  ) {
    return runtime.isEmbeddedWeb && repository.type == 'local';
  }

  static bool _supportsBrowserRemoteOperationsForProfile(
    RepositoryConfig repository,
    AppRuntimeProfile runtime,
  ) {
    return runtime.isWeb && repository.type != 'local';
  }

  static String kindLabelFor(RepositoryConfig repository) {
    if (repository.type == 'local') {
      return 'Local repository';
    }
    return 'Remote ${repository.type}';
  }

  static RepositoryAvailability describe(RepositoryConfig repository) =>
      describeForProfile(repository, AppRuntime.profile);

  static RepositoryAvailability describeForProfile(
    RepositoryConfig repository,
    AppRuntimeProfile runtime,
  ) {
    if (repository.type != 'local') {
      return RepositoryAvailability.available(
        kindLabel: kindLabelFor(repository),
      );
    }

    if (runtime.isNative) {
      return const RepositoryAvailability.available(
        kindLabel: 'Local repository',
        deletesStoredData: true,
      );
    }

    if (runtime.isEmbeddedWeb) {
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
    return operationsFor(repository).availability.isAvailable;
  }

  static bool canRunBackup(RepositoryConfig repository) {
    return operationsFor(repository).backup.isAvailable;
  }

  static bool canRunRestore(RepositoryConfig repository) {
    return operationsFor(repository).restore.isAvailable;
  }

  static bool canRunPrune(RepositoryConfig repository) {
    return operationsFor(repository).prune.isAvailable;
  }

  static bool canManageSnapshots(RepositoryConfig repository) {
    return operationsFor(repository).manageSnapshots.isAvailable;
  }

  static bool canExtractMultipleEntries(RepositoryConfig repository) {
    return operationsFor(repository).multiExtract.isAvailable;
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
