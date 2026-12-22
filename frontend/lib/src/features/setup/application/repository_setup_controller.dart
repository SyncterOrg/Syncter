import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/workspace_providers.dart';
import '../../activity/application/activity_jobs.dart';
import '../../connections/domain/connection.dart';
import '../../backup/data/backup_settings_writer.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/domain/sync_types.dart';
import '../data/engine_cloud_folders.dart';
import '../domain/cloud_folder.dart';

part 'repository_setup_controller.g.dart';

/// Job id of the "Creating backup location" activity job.
const creatingBackupLocationJobId = 'creating-backup-location';

// ============================================================================
// STATE
// ============================================================================

enum RepoSetupStep {
  idle,
  fetchingFolders,
  selectFolder,
  registeringRemote,
  initializingRepository,
  savingRepository,
  done,
  error,
}

class RepoSetupProgressState {
  final RepoSetupStep step;
  final String title;
  final String detail;
  final int currentStage;
  final int totalStages;
  final bool isBusy;
  final String? actionError;

  const RepoSetupProgressState({
    required this.step,
    required this.title,
    required this.detail,
    required this.currentStage,
    required this.totalStages,
    this.isBusy = false,
    this.actionError,
  });

  const RepoSetupProgressState.idle()
    : step = RepoSetupStep.idle,
      title = '',
      detail = '',
      currentStage = 0,
      totalStages = 0,
      isBusy = false,
      actionError = null;
}

// ============================================================================
// CONTROLLER
// ============================================================================

@riverpod
class RepositorySetupController extends _$RepositorySetupController {
  String? _pendingConnectionId;

  /// The backup password or recovery key the person typed to connect an
  /// existing backup. Null when a new backup is created: the engine makes its key.
  String? _pendingPassword;
  bool _pendingUsesRecoveryKey = false;
  String? _pendingPath;
  // A double click on a folder must not create the repository twice (the
  // second init fails with "already initialized").
  bool _selectingFolder = false;
  List<CloudFolder> _pendingFolders = [];

  void _log(String message) {
    debugPrint('[RepositorySetupController] $message');
  }

  Connection? _cachedConnection;

  @override
  AsyncValue<RepoSetupProgressState> build() {
    return const AsyncData(RepoSetupProgressState.idle());
  }

  void cancel() {
    _cachedConnection = null;
    _pendingConnectionId = null;
    _pendingPassword = null;
    _pendingUsesRecoveryKey = false;
    _pendingPath = null;
    _pendingFolders = [];
    state = const AsyncData(RepoSetupProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public API: set up connection and fetch folders
  // --------------------------------------------------------------------------

  Future<void> setup({
    required Connection connection,
    String? password,
    String? path,
  }) async {
    _cachedConnection = connection;
    _pendingConnectionId = connection.id;
    _pendingPassword = password;
    _pendingUsesRecoveryKey = false;
    // The folder name typed on the create screen; it was dropped before, so
    // every cloud-drive backup was named "restic-backups".
    _pendingPath = path;

    final provider = connection.provider;
    if (provider != 'google' &&
        provider != 'onedrive' &&
        provider != 'dropbox') {
      return;
    }

    _setProgress(
      RepoSetupStep.fetchingFolders,
      title: 'Loading your folders',
      detail: 'Fetching top-level folders from ${connection.displayName}.',
    );

    try {
      final remoteName = connection.id;
      await ref
          .read(ffiRepositoryProvider)
          .registerRemoteFromLogin(
            remoteName,
            workspaceId: ref.read(activeSpaceProvider),
          );
      final folders = await ref
          .read(engineCloudFoldersProvider)
          .listFolders(remoteName);

      _pendingFolders = folders;
      _log('Fetched ${folders.length} folders for provider=$provider');

      _showFolderPicker();
    } catch (e, st) {
      _log('Folder fetch failed error=$e');
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: folder selection
  // --------------------------------------------------------------------------

  List<CloudFolder> get pendingFolders => List.unmodifiable(_pendingFolders);

  String get pendingRepoName => _pendingPath ?? 'restic-backups';

  /// Select a folder by its provider-neutral path.
  ///
  /// The picker only needs to pass [CloudFolder.path] back to this
  /// controller. Provider API identifiers stay inside the folder adapter, so
  /// a Google Drive/OneDrive display path can never accidentally be sent to
  /// rclone as an opaque API id.
  Future<void> selectFolder(String? parentPath) async {
    if (_selectingFolder) {
      _log('selectFolder ignored: a selection is already in progress');
      return;
    }
    _selectingFolder = true;
    _log('selectFolder parentPath=$parentPath');
    try {
      await _completeFolderSelection(parentPath);
    } catch (e, st) {
      _log('selectFolder failed error=$e');
      _showFolderPicker(
        detail: 'Select where to store the repository.',
        actionError: _describeError(e),
      );
      debugPrintStack(stackTrace: st);
    } finally {
      _selectingFolder = false;
    }
  }

  Future<void> createFolder(String folderName) async {
    final normalizedName = folderName.trim();
    if (normalizedName.isEmpty) {
      _showFolderPicker(actionError: 'Folder name is required.');
      return;
    }

    final connection = _cachedConnection;
    if (connection == null) {
      _showFolderPicker(actionError: 'Connection not available.');
      return;
    }

    final provider = connection.provider;
    _log('createFolder name=$normalizedName provider=$provider');
    _showFolderPicker(detail: 'Creating "$normalizedName".', isBusy: true);

    try {
      final folder = await ref
          .read(engineCloudFoldersProvider)
          .createFolder(connection.id, normalizedName);

      _pendingFolders = [..._pendingFolders, folder]
        ..sort(
          (left, right) =>
              left.name.toLowerCase().compareTo(right.name.toLowerCase()),
        );
      _log('Created folder id=${folder.id} name=${folder.name}');

      await _completeFolderSelection(folder.path);
    } catch (e, st) {
      _log('createFolder failed error=$e');
      _showFolderPicker(actionError: _describeError(e));
      debugPrintStack(stackTrace: st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: repo creation from static config (non-OAuth backends)
  // --------------------------------------------------------------------------

  Future<RepositoryConfig> createFromConnection({
    required Connection connection,
    required String path,
    String? password,
    bool connectExisting = false,
    bool usesRecoveryKey = false,
  }) async {
    _cachedConnection = connection;
    _pendingConnectionId = connection.id;
    _pendingPassword = password;
    _pendingUsesRecoveryKey = usesRecoveryKey;
    _pendingPath = path;
    return _registerRemote(connectExisting: connectExisting);
  }

  // --------------------------------------------------------------------------
  // Internal: folder selection completion
  // --------------------------------------------------------------------------

  Future<void> _completeFolderSelection(String? parentPath) async {
    _showFolderPicker(
      detail: 'Connecting and preparing the repository.',
      isBusy: true,
    );
    await _withCreateJob(() async {
      final connection = _cachedConnection!;
      final provider = connection.provider;
      final typedPassword = _pendingPassword;
      final backupId = const Uuid().v4();
      final repoName = _pendingPath ?? 'restic-backups';
      final effectivePath = parentPath != null
          ? CloudFolder.joinPath(parentPath, repoName)
          : repoName;
      // The connection's login is named after the connection (its token).
      final remoteName = connection.id;

      _log(
        'Using login remote=$remoteName path=$effectivePath provider=$provider',
      );
      final repository = ref.read(ffiRepositoryProvider);
      final workspaceId = ref.read(activeSpaceProvider);
      await repository.registerRemoteFromLogin(
        remoteName,
        workspaceId: workspaceId,
      );
      // Settings name the workspace, so a workspace backup is listed in its
      // space and its key lands in the workspace bundle.
      await writeBackupSettings(
        repository: repository,
        backupId: backupId,
        name: '$remoteName:$effectivePath',
        policy: const SyncPolicy(),
        storedConfig: connection.rcloneConfig,
        storageName: connection.displayName,
        path: effectivePath,
        workspaceId: workspaceId,
      );

      final connectedExistingRepository = await _initializeOrConnectRepository(
        repository: repository,
        remoteName: remoteName,
        path: effectivePath,
        backupId: backupId,
        password: typedPassword,
        usesRecoveryKey: _pendingUsesRecoveryKey,
      );

      await _persistRepositoryConfig(
        backupId: backupId,
        remoteName: remoteName,
        path: effectivePath,
        storedConfig: connection.rcloneConfig,
        connectedExistingRepository: connectedExistingRepository,
        doneTitle: 'Backup ready',
        doneDetail: connectedExistingRepository
            ? 'The existing backup was connected and is ready to use.'
            : 'The connection succeeded and the backup is available to use.',
      );
    });
  }

  // --------------------------------------------------------------------------
  // Internal: register remote and create repo
  // --------------------------------------------------------------------------

  Future<RepositoryConfig> _registerRemote({
    bool connectExisting = false,
  }) async {
    return _withCreateJob(() async {
      final connection = _cachedConnection!;
      final typedPassword = _pendingPassword;
      final backupId = const Uuid().v4();
      final rawPath = _pendingPath ?? '';

      // The connection's login is named after the connection (its token).
      final remoteName = connection.id;
      final effectivePath = rawPath;

      _setProgress(
        RepoSetupStep.registeringRemote,
        title: 'Connecting cloud backend',
        detail: 'Using the saved sign-in for this storage.',
      );

      final repository = ref.read(ffiRepositoryProvider);
      await repository.registerRemoteFromLogin(
        remoteName,
        workspaceId: ref.read(activeSpaceProvider),
      );
      if (!connectExisting) {
        await writeBackupSettings(
          repository: repository,
          backupId: backupId,
          name: '$remoteName:$effectivePath',
          policy: const SyncPolicy(),
          storedConfig: connection.rcloneConfig,
          storageName: connection.displayName,
          path: effectivePath,
          workspaceId: ref.read(activeSpaceProvider),
        );
      }

      _setProgress(
        RepoSetupStep.initializingRepository,
        title: 'Creating encrypted backup',
        detail: 'Preparing the encrypted backup in cloud storage.',
      );

      final connectedExistingRepository = await _initializeOrConnectRepository(
        repository: repository,
        remoteName: remoteName,
        path: effectivePath,
        backupId: backupId,
        password: typedPassword,
        connectExisting: connectExisting,
        usesRecoveryKey: _pendingUsesRecoveryKey,
      );

      final repositoryConfig = await _persistRepositoryConfig(
        backupId: backupId,
        remoteName: remoteName,
        path: effectivePath,
        storedConfig: connection.rcloneConfig,
        connectedExistingRepository: connectedExistingRepository,
        doneTitle: 'Backup ready',
        doneDetail: connectedExistingRepository
            ? 'The existing backup was connected and is ready to use.'
            : 'The connection succeeded and the backup is available to use.',
      );

      return repositoryConfig;
    });
  }

  Future<T> _withCreateJob<T>(Future<T> Function() action) async {
    final jobs = ref.read(activityJobsProvider.notifier);
    jobs.register(
      const ActivityJob(
        id: creatingBackupLocationJobId,
        role: ToneRole.device,
        icon: 'hard-drive-upload',
        title: 'Creating backup location',
        subtitle: 'Running in the background',
      ),
    );
    try {
      return await action();
    } finally {
      jobs.remove(creatingBackupLocationJobId);
    }
  }

  /// Creates the repository, or checks the one already there when
  /// [connectExisting]. Create on a location that already holds a backup
  /// fails with REPOSITORY_EXISTS: the screen offers Connect existing backup
  /// instead of connecting silently.
  Future<bool> _initializeOrConnectRepository({
    required FFIRepository repository,
    required String remoteName,
    required String path,
    required String backupId,
    String? password,
    bool connectExisting = false,
    bool usesRecoveryKey = false,
  }) async {
    if (connectExisting) {
      _log('Connecting existing repository remoteName=$remoteName path=$path');
      final typed = password;
      if (typed == null || typed.isEmpty) {
        throw StateError('A backup password or recovery key is needed.');
      }
      if (usesRecoveryKey) {
        await repository.connectBackupWithRecoveryKey(
          backupId: backupId,
          recoveryKey: typed,
          remote: remoteName,
          path: path,
        );
      } else {
        await repository.connectBackupKey(backupId: backupId, password: typed);
      }
      // Bound handle: the shared instance can be switched by another screen
      // between connecting and checking.
      final connected = await repository.connectedHandle(remoteName, path);
      await connected.check(backupId);
      _log('Existing repository connected successfully remoteName=$remoteName');
      return true;
    }
    _log('Initializing restic repository remoteName=$remoteName path=$path');
    await repository.initRepository(remoteName, path, backupId);
    _log('Restic repository initialized remoteName=$remoteName');
    return false;
  }

  Future<RepositoryConfig> _persistRepositoryConfig({
    required String backupId,
    required String remoteName,
    required String path,
    required String storedConfig,
    required bool connectedExistingRepository,
    required String doneTitle,
    required String doneDetail,
  }) async {
    _setProgress(
      RepoSetupStep.savingRepository,
      title: connectedExistingRepository
          ? 'Saving existing backup'
          : 'Saving backup settings',
      detail: connectedExistingRepository
          ? 'The existing backup was verified and is being stored locally.'
          : 'Storing the backup configuration locally.',
    );

    final repoConfig = RepositoryConfig(
      id: backupId,
      name: '$remoteName:$path',
      path: path,
      rcloneConfig: storedConfig,
      type: 'rclone',
      remoteName: remoteName,
      connectionId: _pendingConnectionId,
    );
    await ref.read(repositoryConfigServiceProvider).addRepository(repoConfig);

    _log('Repository config stored remoteName=$remoteName');

    _setProgress(RepoSetupStep.done, title: doneTitle, detail: doneDetail);
    return repoConfig;
  }

  // --------------------------------------------------------------------------
  // Helpers
  // --------------------------------------------------------------------------

  void _showFolderPicker({
    String? detail,
    bool isBusy = false,
    String? actionError,
  }) {
    _setProgress(
      RepoSetupStep.selectFolder,
      title: 'Choose a folder',
      detail: detail ?? 'Select where to store the repository.',
      isBusy: isBusy,
      actionError: actionError,
    );
  }

  String _describeError(Object error) {
    // UI-bound: friendly copy only. Raw restic/FFI detail stays in logs.
    return uiErrorMessage(error);
  }

  void _setProgress(
    RepoSetupStep step, {
    required String title,
    required String detail,
    bool isBusy = false,
    String? actionError,
  }) {
    // The setup screen may close while a step is still running.
    if (!ref.mounted) return;
    state = AsyncData(
      RepoSetupProgressState(
        step: step,
        title: title,
        detail: detail,
        currentStage: _currentStageFor(step),
        totalStages: 6,
        isBusy: isBusy,
        actionError: actionError,
      ),
    );
  }

  int _currentStageFor(RepoSetupStep step) {
    switch (step) {
      case RepoSetupStep.idle:
        return 0;
      case RepoSetupStep.fetchingFolders:
        return 1;
      case RepoSetupStep.selectFolder:
        return 2;
      case RepoSetupStep.registeringRemote:
        return 3;
      case RepoSetupStep.initializingRepository:
        return 4;
      case RepoSetupStep.savingRepository:
        return 5;
      case RepoSetupStep.done:
        return 6;
      case RepoSetupStep.error:
        return 0;
    }
  }
}
