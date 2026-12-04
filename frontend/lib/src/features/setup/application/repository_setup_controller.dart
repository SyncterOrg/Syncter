import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../auth/data/sync_client_service.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../data/cloud_folder_repository.dart';
import '../data/oauth_service.dart';
import '../domain/cloud_folder.dart';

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
  // A double click on a folder must not create the repository twice (the
  // second init fails with "already initialized").
  bool _selectingFolder = false;
  Map<String, String>? _pendingRcloneConfig;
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
    _pendingPath = null;
    _pendingRcloneConfig = null;
    _pendingFolders = [];
    state = const AsyncData(RepoSetupProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public API: set up connection and fetch folders
  // --------------------------------------------------------------------------

  Future<void> setup({
    required Connection connection,
    required String password,
    String? path,
  }) async {
    _cachedConnection = connection;
    _pendingConnectionId = connection.id;
    _pendingPassword = password;
    // The folder name typed on the create screen; it was dropped before, so
    // every cloud-drive backup was named "restic-backups".
    _pendingPath = path;
    _pendingRcloneConfig = _decodeRcloneConfig(connection.rcloneConfig);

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
      final folders = await _withAccessToken(
        (repository, accessToken) =>
            repository.listFolders(accessToken: accessToken),
      );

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
      final folder = await _withAccessToken(
        (repository, accessToken) => repository.createFolder(
          accessToken: accessToken,
          name: normalizedName,
        ),
      );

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

  /// Calls the provider's folder API with the cached connection's access
  /// token, refreshed first when it is about to expire and once more if the
  /// provider still rejects it. Access tokens last about an hour and a saved
  /// connection is often reused much later; without this, adding a Google
  /// Drive or OneDrive location an hour after signing in failed with 401.
  /// The refreshed connection is saved and also used to register the remote.
  Future<T> _withAccessToken<T>(
    Future<T> Function(CloudFolderRepository repository, String accessToken)
    call,
  ) async {
    var connection = await _withFreshToken(_cachedConnection!);
    final repository = ref.read(
      cloudFolderRepositoryProvider(connection.provider),
    );
    try {
      return await call(repository, _accessToken(connection));
    } on OAuthApiException catch (error) {
      if (!error.authRejected) rethrow;
      _log('access token rejected; refreshing and retrying');
      connection = await _withFreshToken(connection, force: true);
      return call(repository, _accessToken(connection));
    }
  }

  Future<Connection> _withFreshToken(
    Connection connection, {
    bool force = false,
  }) async {
    final oauth = ref.read(oAuthServiceProvider);
    final config = _decodeRcloneConfig(connection.rcloneConfig);
    final due = force
        ? oauth.canSilentlyRefreshRcloneConfig(config)
        : oauth.shouldRefreshRcloneConfig(config);
    if (!due) return connection;
    final refreshed = await oauth.refreshRcloneConfig(config);
    final tokens = oauth.tokensFromRcloneConfig(refreshed);
    final updated = await ref
        .read(connectionServiceProvider)
        .addOrUpdateConnection(
          connection.copyWith(
            rcloneConfig: jsonEncode(refreshed),
            refreshToken: tokens?.refreshToken ?? connection.refreshToken,
            tokenExpiresAt: tokens?.expiresAt ?? connection.tokenExpiresAt,
          ),
        );
    _log('access token refreshed provider=${connection.provider}');
    _cachedConnection = updated;
    _pendingRcloneConfig = refreshed;
    return updated;
  }

  static String _accessToken(Connection connection) {
    final config = _decodeRcloneConfig(connection.rcloneConfig);
    final token = jsonDecode(config['token'] ?? '{}') as Map<String, dynamic>;
    return token['access_token'] as String;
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
    _pendingRcloneConfig = _decodeRcloneConfig(connection.rcloneConfig);

    return _registerRemote(_pendingRcloneConfig!);
  }

  // --------------------------------------------------------------------------
  // Internal: folder selection completion
  // --------------------------------------------------------------------------

  Future<void> _completeFolderSelection(String? parentPath) async {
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
    final effectivePath = parentPath != null
        ? CloudFolder.joinPath(parentPath, repoName)
        : repoName;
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
      doneTitle: 'Backup ready',
      doneDetail: connectedExistingRepository
          ? 'The existing backup was connected and is ready to use.'
          : 'The connection succeeded and the backup is available to use.',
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
      title: 'Creating encrypted backup',
      detail: 'Preparing the encrypted backup in cloud storage.',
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
      doneTitle: 'Backup ready',
      doneDetail: connectedExistingRepository
          ? 'The existing backup was connected and is ready to use.'
          : 'The connection succeeded and the backup is available to use.',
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

      _log(
        'Repository already exists; validating credentials remoteName=$remoteName path=$path',
      );
      // Bound handle: the shared instance can be switched by another screen
      // between connecting and checking.
      final connected = await repository.connectedHandle(remoteName, path);
      await connected.check(password);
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
          ? 'Saving existing backup'
          : 'Saving backup settings',
      detail: connectedExistingRepository
          ? 'The existing backup was verified and is being stored locally.'
          : 'Storing the backup configuration locally.',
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

        final decoded =
            jsonDecode(connection.rcloneConfig) as Map<String, dynamic>;
        final tokenDataStr = decoded['token'] as String?;
        final tokenData =
            jsonDecode(tokenDataStr ?? '{}') as Map<String, dynamic>;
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
        );
      } catch (e) {
        debugPrint(
          '[RepositorySetupController] sync mirror failed (ignored): $e',
        );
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
        error.message.toLowerCase().contains('backup already contains keys');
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

Map<String, String> _decodeRcloneConfig(String encoded) {
  final decoded = jsonDecode(encoded);
  if (decoded is! Map) {
    throw const FormatException('Saved rclone config must be a JSON object');
  }

  final result = <String, String>{};
  for (final entry in decoded.entries) {
    final key = entry.key;
    if (key is! String) {
      throw const FormatException('Saved rclone config keys must be strings');
    }
    result[key] = entry.value.toString();
  }
  return result;
}
