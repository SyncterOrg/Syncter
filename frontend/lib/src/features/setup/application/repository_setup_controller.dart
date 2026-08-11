import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../setup/data/oauth_service.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../application/oauth_controller.dart' show CloudFolder;

part 'repository_setup_controller.g.dart';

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
  String? _pendingPassword;
  String? _pendingPath;
  Map<String, String>? _pendingRcloneConfig;
  List<CloudFolder> _pendingFolders = [];

  void _log(String message) {
    debugPrint('[RepositorySetupController] $message');
  }

  Connection _connectionFromState() {
    throw StateError('Use setup() to provide a connection first.');
  }

  Connection? _cachedConnection;

  @override
  AsyncValue<RepoSetupProgressState> build() {
    return const AsyncData(RepoSetupProgressState.idle());
  }

  Future<T> _runWithCloudSession<T>(
    Future<T> Function(String accessToken, Connection connection) action,
  ) async {
    final connection = _cachedConnection;
    if (connection == null) throw StateError('No connection set up.');
    final decoded = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
    final tokenDataStr = decoded['token'] as String?;
    if (tokenDataStr == null || tokenDataStr.isEmpty) {
      throw Exception('No tokens in connection config.');
    }
    final tokenData = jsonDecode(tokenDataStr) as Map<String, dynamic>;
    final accessToken = tokenData['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('No access token in connection.');
    }
    return action(accessToken, connection);
  }

  Future<void> _runWithPendingCloudSession<T>(
    Future<T> Function(String accessToken) action,
  ) async {
    final connection = _cachedConnection;
    if (connection == null) throw StateError('No connection set up.');
    final decoded = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
    final tokenDataStr = decoded['token'] as String?;
    if (tokenDataStr == null || tokenDataStr.isEmpty) {
      throw Exception('No tokens in connection config.');
    }
    final tokenData = jsonDecode(tokenDataStr) as Map<String, dynamic>;
    final accessToken = tokenData['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw Exception('No access token in connection.');
    }
    await action(accessToken);
  }

  // --------------------------------------------------------------------------
  // Public API: set up connection and fetch folders
  // --------------------------------------------------------------------------

  Future<void> setup({
    required Connection connection,
    required String password,
  }) async {
    _cachedConnection = connection;
    _pendingConnectionId = connection.id;
    _pendingPassword = password;
    _pendingRcloneConfig = jsonDecode(connection.rcloneConfig)
            .cast<String, dynamic>()
            .map((k, v) => MapEntry(k, v.toString()));

    final provider = connection.provider;
    if (provider != 'google' && provider != 'onedrive' && provider != 'dropbox') {
      return;
    }

    _setProgress(
      RepoSetupStep.fetchingFolders,
      title: 'Loading your folders',
      detail: 'Fetching top-level folders from ${connection.displayName}.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      final decoded = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
      final tokenDataStr = decoded['token'] as String?;
      final tokenData = jsonDecode(tokenDataStr ?? '{}') as Map<String, dynamic>;
      final accessToken = tokenData['access_token'] as String;

      List<CloudFolder> folders;
      if (provider == 'google') {
        folders = await service.listGoogleDriveFolders(accessToken);
      } else if (provider == 'onedrive') {
        folders = await service.listOneDriveFolders(accessToken);
      } else if (provider == 'dropbox') {
        folders = await service.listDropboxFolders(accessToken);
      } else {
        folders = [];
      }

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

  Future<void> selectFolder(String? parentId) async {
    _log('selectFolder parentId=$parentId');
    try {
      await _completeFolderSelection(parentId);
    } catch (e, st) {
      _log('selectFolder failed error=$e');
      _showFolderPicker(
        detail: 'Select where to store the repository.',
        actionError: _describeError(e),
      );
      debugPrintStack(stackTrace: st);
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
    _showFolderPicker(
      detail: 'Creating "$normalizedName".',
      isBusy: true,
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      final decoded = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
      final tokenDataStr = decoded['token'] as String?;
      final tokenData = jsonDecode(tokenDataStr ?? '{}') as Map<String, dynamic>;
      final accessToken = tokenData['access_token'] as String;

      final folder = switch (provider) {
        'google' => await service.createGoogleDriveFolder(accessToken, normalizedName),
        'onedrive' => await service.createOneDriveFolder(accessToken, normalizedName),
        'dropbox' => await service.createDropboxFolder(accessToken, normalizedName),
        _ => throw StateError('Folder creation not supported for provider: $provider'),
      };

      _pendingFolders = [..._pendingFolders, folder]
        ..sort((left, right) =>
            left.name.toLowerCase().compareTo(right.name.toLowerCase()));
      _log('Created folder id=${folder.id} name=${folder.name}');

      await _completeFolderSelection(folder.id);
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
    required String password,
  }) async {
    _cachedConnection = connection;
    _pendingConnectionId = connection.id;
    _pendingPassword = password;
    _pendingPath = path;
    _pendingRcloneConfig = jsonDecode(connection.rcloneConfig)
            .cast<String, dynamic>()
            .map((k, v) => MapEntry(k, v.toString()));

    return _registerRemote(_pendingRcloneConfig!);
  }

  // --------------------------------------------------------------------------
  // Internal: folder selection completion
  // --------------------------------------------------------------------------

  Future<void> _completeFolderSelection(String? parentId) async {
    _showFolderPicker(
      detail: 'Connecting and preparing the repository.',
      isBusy: true,
    );

    final config = _pendingRcloneConfig;
    if (config == null) throw StateError('No rclone config pending');

    final connection = _cachedConnection!;
    final provider = connection.provider;
    final password = _pendingPassword!;
    final repoName = _pendingPath ?? 'restic-backups';
    final effectivePath = parentId != null ? '$parentId/$repoName' : repoName;
    final remoteName =
        '${provider}_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}';

    _log('Writing rclone config remoteName=$remoteName path=$effectivePath');
    final repository = ref.read(ffiRepositoryProvider);
    await repository.registerRemote(remoteName, config);

    final connectedExistingRepository = await _initializeOrConnectRepository(
      repository: repository,
      remoteName: remoteName,
      path: effectivePath,
      password: password,
    );

    final repositoryConfig = await _persistRepositoryConfig(
      remoteName: remoteName,
      path: effectivePath,
      password: password,
      rcloneConfig: config,
      connectedExistingRepository: connectedExistingRepository,
      doneTitle: 'Cloud repository ready',
      doneDetail: connectedExistingRepository
          ? 'The existing repository was connected and is ready to use.'
          : 'The connection succeeded and the repository is available to use.',
    );

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: config,
      repository: repositoryConfig,
    );
  }

  // --------------------------------------------------------------------------
  // Internal: register remote and create repo
  // --------------------------------------------------------------------------

  Future<RepositoryConfig> _registerRemote(
    Map<String, String> rcloneConfig,
  ) async {
    final connection = _cachedConnection!;
    final provider = connection.provider;
    final password = _pendingPassword!;
    final rawPath = _pendingPath ?? '';

    final remoteName =
        '${provider}_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}';
    final effectivePath = rawPath;

    _setProgress(
      RepoSetupStep.registeringRemote,
      title: 'Connecting cloud backend',
      detail: 'Writing the cloud remote configuration.',
    );

    final repository = ref.read(ffiRepositoryProvider);
    await repository.registerRemote(remoteName, rcloneConfig);

    _setProgress(
      RepoSetupStep.initializingRepository,
      title: 'Creating encrypted repository',
      detail: 'Initializing the restic repository on the cloud destination.',
    );

    final connectedExistingRepository = await _initializeOrConnectRepository(
      repository: repository,
      remoteName: remoteName,
      path: effectivePath,
      password: password,
    );

    final repositoryConfig = await _persistRepositoryConfig(
      remoteName: remoteName,
      path: effectivePath,
      password: password,
      rcloneConfig: rcloneConfig,
      connectedExistingRepository: connectedExistingRepository,
      doneTitle: 'Repository ready',
      doneDetail: connectedExistingRepository
          ? 'The existing repository was connected and is ready to use.'
          : 'The connection succeeded and the repository is available to use.',
    );

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: rcloneConfig,
      repository: repositoryConfig,
    );

    return repositoryConfig;
  }

  Future<bool> _initializeOrConnectRepository({
    required FFIRepository repository,
    required String remoteName,
    required String path,
    required String password,
  }) async {
    try {
      _log('Initializing restic repository remoteName=$remoteName path=$path');
      await repository.initRepository(remoteName, path, password);
      _log('Restic repository initialized remoteName=$remoteName');
      return false;
    } catch (error) {
      if (!_isExistingRepositoryError(error)) rethrow;

      _log('Repository already exists; validating credentials remoteName=$remoteName path=$path');
      await repository.connect(remoteName, path);
      await repository.check(password);
      _log('Existing repository connected successfully remoteName=$remoteName');
      return true;
    }
  }

  Future<RepositoryConfig> _persistRepositoryConfig({
    required String remoteName,
    required String path,
    required String password,
    required Map<String, String> rcloneConfig,
    required bool connectedExistingRepository,
    required String doneTitle,
    required String doneDetail,
  }) async {
    _setProgress(
      RepoSetupStep.savingRepository,
      title: connectedExistingRepository
          ? 'Saving existing repository'
          : 'Saving repository settings',
      detail: connectedExistingRepository
          ? 'The existing repository was verified and is being stored locally.'
          : 'Storing the repository configuration locally.',
    );

    final repoConfig = RepositoryConfig(
      id: const Uuid().v4(),
      name: '$remoteName:$path',
      path: path,
      password: password,
      rcloneConfig: jsonEncode(rcloneConfig),
      type: 'rclone',
      remoteName: remoteName,
      connectionId: _pendingConnectionId,
    );
    await ref.read(repositoryConfigServiceProvider).addRepository(repoConfig);

    _log('Repository config stored remoteName=$remoteName');

    _setProgress(RepoSetupStep.done, title: doneTitle, detail: doneDetail);
    return repoConfig;
  }

  void _mirrorToServer({
    required String provider,
    required String remoteName,
    required Map<String, String> rcloneConfig,
    required RepositoryConfig repository,
  }) {
    Future(() async {
      try {
        final syncPreferences = await ref
            .read(syncPreferencesServiceProvider)
            .getSettings();
        if (!syncPreferences.syncOnConfigurationChange) return;

        final syncService = ref.read(syncClientServiceProvider);
        if (!syncService.isLoggedIn) return;

        final connection = _cachedConnection;
        if (connection == null) return;

        final decoded = jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
        final tokenDataStr = decoded['token'] as String?;
        final tokenData = jsonDecode(tokenDataStr ?? '{}') as Map<String, dynamic>;
        final accessToken = tokenData['access_token'] as String? ?? '';

        await syncService.storeOAuthCredentials(
          provider: provider,
          remoteName: remoteName,
          rcloneConfig: jsonEncode(rcloneConfig),
          oauthToken: accessToken,
          refreshToken: connection.refreshToken ?? '',
          repositoryName: repository.name,
          repositoryPath: repository.path,
          repositoryType: repository.type,
          repositoryPassword: repository.password,
        );
      } catch (e) {
        debugPrint('[RepositorySetupController] sync mirror failed (ignored): $e');
      }
    });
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

  bool _isExistingRepositoryError(Object error) {
    return error is FfiException &&
        error.code == 'INIT_ERROR' &&
        error.message.toLowerCase().contains('repository already contains keys');
  }

  String _describeError(Object error) {
    if (error is FfiException) return error.message;
    return error.toString();
  }

  void _setProgress(
    RepoSetupStep step, {
    required String title,
    required String detail,
    bool isBusy = false,
    String? actionError,
  }) {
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
