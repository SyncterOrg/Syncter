import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/workspace_providers.dart';
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/job_results.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/backup_location_setup.dart';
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
}

class RepoSetupProgressState {
  final RepoSetupStep step;
  final String title;
  final String detail;
  final int currentStage;
  final int totalStages;
  final bool isBusy;
  final String? actionError;

  /// The path that turned out to hold a backup already: the form offers to
  /// connect it.
  final String? holdsBackupAt;

  const RepoSetupProgressState({
    required this.step,
    required this.title,
    required this.detail,
    required this.currentStage,
    required this.totalStages,
    this.isBusy = false,
    this.actionError,
  }) : holdsBackupAt = null;

  const RepoSetupProgressState.idle({this.holdsBackupAt})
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
  /// Counts the runs. A step that belongs to an older run changes nothing any
  /// more: the person cancelled or started again.
  int _run = 0;

  // A double click on a folder must not create the repository twice (the
  // second init fails with "already initialized").
  bool _creating = false;

  /// The backup is being written on the storage; it is finished and saved even
  /// when the person cancels now.
  bool _finishing = false;

  // What the folder picker is choosing for.
  Connection? _pickerConnection;
  String _pickerFolderName = 'restic-backups';
  List<CloudFolder> _pendingFolders = const [];

  void _log(String message) {
    debugPrint('[RepositorySetupController] $message');
  }

  @override
  AsyncValue<RepoSetupProgressState> build() {
    return const AsyncData(RepoSetupProgressState.idle());
  }

  /// Stops the set-up. True when the backup is already being written: it is
  /// then finished in the background and appears in the list.
  bool cancel() {
    _run++;
    state = const AsyncData(RepoSetupProgressState.idle());
    return _finishing;
  }

  // --------------------------------------------------------------------------
  // Public API: list the folders of a cloud drive
  // --------------------------------------------------------------------------

  /// Shows the folders of a cloud drive to put the folder [path] into. Other
  /// storage has no picker.
  Future<void> setup({required Connection connection, String? path}) async {
    final provider = connection.provider;
    if (provider != 'google' &&
        provider != 'onedrive' &&
        provider != 'dropbox') {
      return;
    }
    final run = ++_run;
    _pickerConnection = connection;
    _pickerFolderName = path ?? 'restic-backups';

    _setProgress(
      run,
      RepoSetupStep.fetchingFolders,
      title: 'Loading your folders',
      detail: 'Fetching top-level folders from ${connection.displayName}.',
    );

    try {
      final remoteName = connection.id;
      final cloudFolders = ref.read(engineCloudFoldersProvider);
      await ref
          .read(ffiRepositoryProvider)
          .registerRemoteFromLogin(
            remoteName,
            workspaceId: ref.read(activeSpaceProvider),
          );
      if (run != _run) return;
      final folders = await cloudFolders.listFolders(remoteName);
      if (run != _run) return;

      _pendingFolders = folders;
      _log('Fetched ${folders.length} folders for provider=$provider');

      _showFolderPicker(run);
    } catch (e, st) {
      _log('Folder fetch failed error=$e');
      if (run == _run && ref.mounted) state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: folder selection
  // --------------------------------------------------------------------------

  List<CloudFolder> get pendingFolders => List.unmodifiable(_pendingFolders);

  String get pendingRepoName => _pickerFolderName;

  /// Select a folder by its provider-neutral path.
  ///
  /// The picker only needs to pass [CloudFolder.path] back to this
  /// controller. Provider API identifiers stay inside the folder adapter, so
  /// a Google Drive/OneDrive display path can never accidentally be sent to
  /// rclone as an opaque API id.
  Future<void> selectFolder(String? parentPath) async {
    final connection = _pickerConnection;
    if (_creating || connection == null) {
      _log('selectFolder ignored: a selection is already in progress');
      return;
    }
    final run = _run;
    final path = parentPath != null
        ? CloudFolder.joinPath(parentPath, _pickerFolderName)
        : _pickerFolderName;
    _log('selectFolder path=$path');
    _showFolderPicker(
      run,
      detail: 'Creating the backup in “$path”.',
      isBusy: true,
    );
    try {
      await _createBackup(run, connection, path);
    } on SetupCancelled {
      _log('selectFolder cancelled');
    } catch (e, st) {
      _log('selectFolder failed error=$e');
      debugPrintStack(stackTrace: st);
      if (run != _run || !ref.mounted) return;
      if (e is FfiException && e.code == 'REPOSITORY_EXISTS') {
        state = AsyncData(RepoSetupProgressState.idle(holdsBackupAt: path));
        return;
      }
      // UI-bound: friendly copy only. Raw restic/FFI detail stays in logs.
      _showFolderPicker(run, actionError: uiErrorMessage(e));
    }
  }

  // --------------------------------------------------------------------------
  // Public API: a backup at a typed path
  // --------------------------------------------------------------------------

  /// Creates the backup at [path], or opens the one already there with
  /// [password], a password or a recovery key. Create on a location that holds
  /// a backup fails with REPOSITORY_EXISTS: the screen offers Connect existing
  /// backup instead of connecting silently.
  ///
  /// Null when the person cancelled first.
  Future<RepositoryConfig?> createFromConnection({
    required Connection connection,
    required String path,
    String? password,
    bool connectExisting = false,
    bool usesRecoveryKey = false,
  }) async {
    final run = ++_run;
    try {
      _setProgress(
        run,
        RepoSetupStep.registeringRemote,
        title: 'Connecting cloud backend',
        detail: 'Using the saved sign-in for this storage.',
      );
      return connectExisting
          ? await _connectBackup(
              run,
              connection,
              path,
              secret: password ?? '',
              usesRecoveryKey: usesRecoveryKey,
            )
          : await _createBackup(run, connection, path);
    } on SetupCancelled {
      return null;
    } catch (_) {
      if (run != _run) return null;
      // The form is back with what was typed; the screen says what failed.
      if (ref.mounted) state = const AsyncData(RepoSetupProgressState.idle());
      rethrow;
    }
  }

  // --------------------------------------------------------------------------
  // Internal: create or connect, then save
  // --------------------------------------------------------------------------

  Future<RepositoryConfig> _createBackup(
    int run,
    Connection connection,
    String path,
  ) => _withCreateJob(() async {
    final repository = ref.read(ffiRepositoryProvider);
    final configs = ref.read(repositoryConfigServiceProvider);
    final container = ref.container;
    final workspaceId = ref.read(activeSpaceProvider);
    final backup = _backupRow(connection, path);

    await repository.registerRemoteFromLogin(
      connection.id,
      workspaceId: workspaceId,
    );
    if (run != _run) throw const SetupCancelled();

    _setProgress(
      run,
      RepoSetupStep.initializingRepository,
      title: 'Creating encrypted backup',
      detail: 'Preparing the encrypted backup in cloud storage.',
    );
    final results = ref.read(jobResultsProvider.notifier);
    _finishing = true;
    try {
      await createBackupAt(
        repository: repository,
        backup: backup,
        storageName: connection.displayName,
        workspaceId: workspaceId,
      );
      _setProgress(
        run,
        RepoSetupStep.savingRepository,
        title: 'Saving backup settings',
        detail: 'Storing the backup configuration locally.',
      );
      await configs.addRepository(backup);
    } on Object catch (error) {
      // Cancelled meanwhile: the person was told that it would be ready soon.
      if (run != _run) {
        unawaited(
          results.report(
            message: "Couldn't create ${backup.name}",
            sub: uiErrorMessage(error),
            type: ToneToastType.error,
          ),
        );
      }
      rethrow;
    } finally {
      _finishing = false;
    }
    // Also when the screen is gone: the new backup must show up in the list.
    container.invalidate(repositoriesProvider);
    _setProgress(
      run,
      RepoSetupStep.done,
      title: 'Backup ready',
      detail: 'The connection succeeded and the backup is available to use.',
    );
    return backup;
  });

  Future<RepositoryConfig> _connectBackup(
    int run,
    Connection connection,
    String path, {
    required String secret,
    required bool usesRecoveryKey,
  }) async {
    final repository = ref.read(ffiRepositoryProvider);
    final configs = ref.read(repositoryConfigServiceProvider);
    final container = ref.container;
    final workspaceId = ref.read(activeSpaceProvider);

    await repository.registerRemoteFromLogin(
      connection.id,
      workspaceId: workspaceId,
    );
    if (run != _run) throw const SetupCancelled();

    _setProgress(
      run,
      RepoSetupStep.initializingRepository,
      title: 'Opening the backup',
      detail: 'Checking its key. A large backup takes a moment.',
    );
    final saved = await connectBackupAt(
      repository: repository,
      configs: configs,
      backup: _backupRow(connection, path),
      secret: secret,
      secretIsRecoveryKey: usesRecoveryKey,
      storageName: connection.displayName,
      workspaceId: workspaceId,
      isCancelled: () => run != _run,
    );
    await configs.addRepository(saved);
    container.invalidate(repositoriesProvider);
    _setProgress(
      run,
      RepoSetupStep.done,
      title: 'Backup ready',
      detail: 'The existing backup was connected and is ready to use.',
    );
    return saved;
  }

  RepositoryConfig _backupRow(Connection connection, String path) {
    // The last folder names the backup, as for one on this device. The
    // suggested folder says nothing, so the storage does.
    final folder = path
        .split('/')
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    return RepositoryConfig(
      id: const Uuid().v4(),
      name: folder.isEmpty || folder == 'restic-backups'
          ? connection.displayName
          : folder,
      path: path,
      rcloneConfig: connection.rcloneConfig,
      type: 'rclone',
      // The connection's login is named after the connection (its token).
      remoteName: connection.id,
      connectionId: connection.id,
    );
  }

  Future<T> _withCreateJob<T>(Future<T> Function() action) async {
    _creating = true;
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
      _creating = false;
      jobs.remove(creatingBackupLocationJobId);
    }
  }

  // --------------------------------------------------------------------------
  // Helpers
  // --------------------------------------------------------------------------

  void _showFolderPicker(
    int run, {
    String? detail,
    bool isBusy = false,
    String? actionError,
  }) {
    _setProgress(
      run,
      RepoSetupStep.selectFolder,
      title: 'Choose a folder',
      detail: detail ?? 'Select where to store the repository.',
      isBusy: isBusy,
      actionError: actionError,
    );
  }

  void _setProgress(
    int run,
    RepoSetupStep step, {
    required String title,
    required String detail,
    bool isBusy = false,
    String? actionError,
  }) {
    // The setup screen may close while a step is still running.
    if (run != _run || !ref.mounted) return;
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
    }
  }
}
