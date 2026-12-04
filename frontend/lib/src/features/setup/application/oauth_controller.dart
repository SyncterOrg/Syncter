import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/oauth/oauth_constants.dart';
import '../../../core/oauth/oauth_loopback_server.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../data/cloud_folder_repository.dart';
import '../data/pending_oauth_session_service.dart';
import '../data/oauth_service.dart';
import '../domain/cloud_folder.dart';

part 'oauth_controller.g.dart';

// ============================================================================
// STATE
// ============================================================================

enum OAuthStep {
  idle,
  connecting, // shown immediately after tapping connect
  launching,
  waitingForBrowser,
  receivingCallback,
  exchangingToken,
  fetchingCloudMetadata,
  creatingRemoteConfig,
  selectBucket,
  selectFolder,
  registeringRemote,
  initializingRepository,
  savingRepository,
  finalizing,
  done,
  error,
}

class OAuthProgressState {
  final OAuthStep step;
  final String provider;
  final String title;
  final String detail;
  final int currentStage;
  final int totalStages;
  final bool isBusy;
  final String? actionError;

  const OAuthProgressState({
    required this.step,
    required this.provider,
    required this.title,
    required this.detail,
    required this.currentStage,
    required this.totalStages,
    this.isBusy = false,
    this.actionError,
  });

  const OAuthProgressState.idle()
    : step = OAuthStep.idle,
      provider = '',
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
class OAuthController extends _$OAuthController {
  StreamSubscription<Uri>? _linkSub;
  OAuthLoopbackServer? _loopbackServer;

  void _log(String message) {
    debugPrint('[OAuthController] $message');
  }

  String _mask(String? value, {int visible = 8}) {
    if (value == null || value.isEmpty) return '<empty>';
    if (value.length <= visible) return value;
    return '${value.substring(0, visible)}...';
  }

  Future<String> _ensurePendingAccessToken({bool forceRefresh = false}) async {
    final provider = _pendingProvider;
    final tokens = _pendingTokens;
    if (provider == null || tokens == null || tokens.accessToken.isEmpty) {
      throw Exception('Cloud session expired. Start the sign-in flow again.');
    }

    final service = ref.read(oAuthServiceProvider);
    final refreshToken = tokens.refreshToken?.trim();
    final canRefresh =
        (provider == 'google' ||
            provider == 'onedrive' ||
            provider == 'dropbox') &&
        refreshToken != null &&
        refreshToken.isNotEmpty;
    final needsRefresh = forceRefresh || service.shouldRefreshTokens(tokens);
    if (!needsRefresh || !canRefresh) {
      return tokens.accessToken;
    }

    try {
      final refreshed = await service.refreshTokens(
        provider: provider,
        refreshToken: refreshToken,
        clientIdHint:
            _pendingRcloneConfig?['client_id']?.trim() ?? tokens.clientIdHint,
      );
      _pendingTokens = refreshed;

      final currentConfig = _pendingRcloneConfig;
      if (currentConfig != null) {
        _pendingRcloneConfig = service.withTokensOnRcloneConfig(
          currentConfig,
          refreshed,
        );
      }

      _log(
        'Silently refreshed pending tokens provider=$provider expiresAt=${refreshed.expiresAt}',
      );
      return refreshed.accessToken;
    } on OAuthRefreshException catch (error) {
      _log(
        'Pending token refresh failed provider=$provider requires_ui=${error.userInteractionRequired} error=$error',
      );
      if (!forceRefresh) {
        return tokens.accessToken;
      }
      throw Exception(
        'Cloud session expired. Reconnect the account and try again.',
      );
    }
  }

  Future<T> _runWithPendingCloudSession<T>(
    Future<T> Function(String accessToken) action,
  ) async {
    var accessToken = await _ensurePendingAccessToken();
    try {
      return await action(accessToken);
    } on OAuthApiException catch (error) {
      if (!error.authRejected) {
        rethrow;
      }
      accessToken = await _ensurePendingAccessToken(forceRefresh: true);
      return action(accessToken);
    }
  }

  // State held between async steps
  String? _pendingState;
  String? _pendingProvider;
  String? _pendingPassword;
  String? _pendingPath; // repo name / folder name for OAuth providers
  String? _pendingRedirectUri;
  OAuthTokens? _pendingTokens;
  String? _pendingCfApiToken; // Cloudflare guided
  bool _pendingUseCustomProviderCredentials = false;
  String? _pendingClientIdHint;
  Map<String, String>?
  _pendingRcloneConfig; // built rclone config, held until folder chosen
  RepositoryConfig? _pendingReconnectRepository;

  // R2 bucket options populated before OAuthStep.selectBucket
  List<({String accountId, String bucketName})> _pendingBuckets = [];

  // Cloud folder options populated before OAuthStep.selectFolder
  List<CloudFolder> _pendingFolders = [];

  @override
  AsyncValue<OAuthProgressState> build() {
    ref.onDispose(() {
      _linkSub?.cancel();
      _loopbackServer?.close();
    });
    return const AsyncData(OAuthProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public API: start OAuth flow (Google / OneDrive / Dropbox)
  // --------------------------------------------------------------------------

  bool _usesLoopbackCallback(String provider) {
    // Web completes the callback by reloading the page with the query string;
    // only native targets can bind a localhost loopback server.
    return !kIsWeb && (provider == 'google' || provider == 'dropbox');
  }

  Future<void> startOAuth({
    required String provider,
    required String password,
    required String path,
    RepositoryConfig? reconnectRepository,
    Map<String, String>? existingRcloneConfig,
    bool useCustomProviderCredentials = false,
    String? clientIdHint,
  }) async {
    _log('startOAuth provider=$provider path=$path');
    _reset();

    final effectiveClientIdHint = clientIdHint?.trim().isNotEmpty == true
        ? clientIdHint!.trim()
        : existingRcloneConfig?['client_id']?.trim();

    _pendingProvider = provider;
    _pendingPassword = password;
    _pendingPath = path;
    _pendingReconnectRepository = reconnectRepository;
    _pendingRcloneConfig = existingRcloneConfig;
    _pendingUseCustomProviderCredentials = useCustomProviderCredentials;
    _pendingClientIdHint = effectiveClientIdHint;

    // ── Show "connecting" state immediately ──────────────────────────────────
    _setProgress(
      OAuthStep.connecting,
      title: reconnectRepository == null
          ? 'Connecting to ${_providerDisplayName(provider)}'
          : 'Reconnecting ${_providerDisplayName(provider)}',
      detail: reconnectRepository == null
          ? 'Preparing the secure sign-in flow. Your browser will open shortly.'
          : 'Preparing a secure re-authorization flow. Your browser will open shortly.',
    );

    _setProgress(
      OAuthStep.launching,
      title: 'Preparing secure sign-in',
      detail: 'Opening the provider authorization page and setting up the callback.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      int? loopbackPort;
      if (_usesLoopbackCallback(provider)) {
        final registeredPorts = OAuthConstants.loopbackPortsForProvider(
          provider,
        );
        loopbackPort = await _startLoopbackServer(
          preferredPorts: registeredPorts,
          allowFallbackPort: !OAuthConstants.requiresRegisteredLoopbackPort(
            provider,
          ),
        );
        _log('Loopback server started for $provider on port=$loopbackPort');
      }

      final (:url, :state, :pkceVerifier, :redirectUri) = await service
          .buildAuthUrl(
            provider,
            loopbackPort: loopbackPort,
            useCustomProviderCredentials: useCustomProviderCredentials,
            clientIdHint: effectiveClientIdHint,
          );
      _pendingState = state;
      _pendingRedirectUri = redirectUri;

      _log(
        'OAuth prepared provider=$provider redirectUri=$redirectUri '
        'state=${_mask(state)} verifier=${_mask(pkceVerifier)}',
      );

      if (kIsWeb) {
        await _savePendingWebSession();
      }

      final launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      _log('Browser launch result for provider=$provider launched=$launched');
      if (!launched) throw Exception('Could not open browser');

      _setProgress(
        OAuthStep.waitingForBrowser,
        title: reconnectRepository == null
            ? 'Waiting for browser sign-in'
            : 'Waiting for browser re-authorization',
        detail: reconnectRepository == null
            ? 'Finish authorizing ${_providerDisplayName(provider)} in your browser. This window will update automatically.'
            : 'Finish re-authorizing ${_providerDisplayName(provider)} in your browser. This window will update automatically.',
      );
      if (!_usesLoopbackCallback(provider)) {
        _log('Listening for deep-link callback for provider=$provider');
        _listenForDeepLink();
      } else {
        _log('Waiting for loopback callback for provider=$provider');
      }
    } catch (e, st) {
      _log('startOAuth failed for provider=$provider error=$e');
      _closeLoopbackServer();
      unawaited(_clearPendingWebSession());
      state = AsyncError(e, st);
    }
  }

  Future<void> startReconnect({
    required RepositoryConfig repository,
    required String password,
  }) async {
    final rawConfig = repository.rcloneConfig?.trim();
    if (rawConfig == null || rawConfig.isEmpty) {
      throw Exception(
        'This backup has no stored cloud configuration to reconnect.',
      );
    }

    final decoded = jsonDecode(rawConfig);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Stored cloud configuration is invalid.');
    }

    final existingConfig = <String, String>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value == null) {
        continue;
      }
      existingConfig[entry.key] = value.toString();
    }

    final service = ref.read(oAuthServiceProvider);
    final provider = service.providerForRcloneConfig(existingConfig);
    if (provider != 'google' &&
        provider != 'onedrive' &&
        provider != 'dropbox') {
      throw Exception(
        'Reconnect is currently available for Google Drive, OneDrive, and Dropbox backups only.',
      );
    }

    await startOAuth(
      provider: provider!,
      password: password,
      path: repository.path,
      reconnectRepository: repository,
      existingRcloneConfig: existingConfig,
      clientIdHint: existingConfig['client_id'],
    );
  }

  Future<void> resumeFromWebCallback(Uri uri) async {
    if (!kIsWeb) {
      return;
    }

    final hasOAuthParams =
        uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (!hasOAuthParams) {
      return;
    }

    final pending = await ref.read(pendingOAuthSessionServiceProvider).load();
    if (pending == null) {
      return;
    }

    _reset();
    _pendingProvider = pending.provider;
    _pendingPassword = pending.password;
    _pendingPath = pending.path;
    _pendingUseCustomProviderCredentials = pending.useCustomProviderCredentials;
    _pendingClientIdHint = pending.clientIdHint;
    _pendingRedirectUri = ref
        .read(oAuthServiceProvider)
        .redirectUriForProvider(pending.provider);

    final reconnectId = pending.reconnectRepositoryId?.trim();
    if (reconnectId != null && reconnectId.isNotEmpty) {
      final repository = await ref
          .read(repositoryConfigServiceProvider)
          .getRepository(reconnectId);
      _pendingReconnectRepository = repository;

      final rawConfig = repository?.rcloneConfig?.trim();
      if (rawConfig != null && rawConfig.isNotEmpty) {
        final decoded = jsonDecode(rawConfig);
        if (decoded is Map<String, dynamic>) {
          _pendingRcloneConfig = {
            for (final entry in decoded.entries)
              if (entry.value != null) entry.key: entry.value.toString(),
          };
        }
      }
    }

    final error = uri.queryParameters['error'];
    if (error != null) {
      await _clearPendingWebSession();
      state = AsyncError(
        Exception(
          'OAuth error from provider: $error '
          '(${uri.queryParameters['error_description'] ?? ''})',
        ),
        StackTrace.current,
      );
      return;
    }

    final returnedState = uri.queryParameters['state'];
    final code = uri.queryParameters['code'];
    if (returnedState == null ||
        returnedState.isEmpty ||
        code == null ||
        code.isEmpty) {
      await _clearPendingWebSession();
      state = AsyncError(
        Exception('OAuth callback missing authorization state or code'),
        StackTrace.current,
      );
      return;
    }

    _setProgress(
      OAuthStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the callback and exchanging the authorization code.',
    );
    await _exchangeCode(code, returnedState: returnedState);
  }

  // --------------------------------------------------------------------------
  // Public API: start Cloudflare guided (static S3 key) flow
  // --------------------------------------------------------------------------

  Future<void> startCloudflareGuided({
    required String apiToken,
    required String password,
    required String path,
  }) async {
    _reset();

    _pendingProvider = 'cloudflare';
    _pendingPassword = password;
    _pendingPath = path;
    _pendingCfApiToken = apiToken;

    // ── Show "connecting" state immediately ──────────────────────────────────
    _setProgress(
      OAuthStep.connecting,
      title: 'Connecting to Cloudflare R2',
      detail: 'Validating your API token and preparing the connection.',
    );
    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Reading Cloudflare account',
      detail: 'Validating your API token and loading available R2 buckets.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      _pendingBuckets = await service.listR2Buckets(apiToken);

      if (_pendingBuckets.isEmpty) {
        throw Exception('No R2 buckets found for this API token');
      }

      if (_pendingBuckets.length == 1) {
        final bucket = _pendingBuckets.first;
        await _registerR2WithApiToken(
          apiToken: apiToken,
          accountId: bucket.accountId,
          bucketName: bucket.bucketName,
        );
      } else {
        _setProgress(
          OAuthStep.selectBucket,
          title: 'Choose a bucket',
          detail: 'Select which R2 bucket should hold this repository.',
        );
      }
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: register a remote using a pre-built rclone config map
  // --------------------------------------------------------------------------

  Future<void> startWithStaticConfig({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String password,
    required String path,
  }) async {
    _reset();
    _pendingProvider = provider;
    _pendingPassword = password;
    _pendingPath = path;
    await _registerRemote(rcloneConfig);
  }

  // --------------------------------------------------------------------------
  // Public API: bucket selection (R2 only)
  // --------------------------------------------------------------------------

  Future<void> selectBucket(String bucketName) async {
    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Preparing cloud access',
      detail: 'Creating temporary credentials for the selected bucket.',
    );

    try {
      if (_pendingCfApiToken != null) {
        final entry = _pendingBuckets.firstWhere(
          (b) => b.bucketName == bucketName,
          orElse: () => throw Exception('Bucket not found: $bucketName'),
        );
        await _registerR2WithApiToken(
          apiToken: _pendingCfApiToken!,
          accountId: entry.accountId,
          bucketName: bucketName,
        );
      } else if (_pendingTokens != null) {
        throw UnimplementedError(
          'Cloudflare Marketplace OAuth bucket selection not yet implemented',
        );
      }
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: folder selection (Google Drive / OneDrive)
  // --------------------------------------------------------------------------

  /// Called when user selects a parent folder from [_FolderPicker].
  ///
  /// The picker passes the provider-neutral [CloudFolder.path].  API ids are
  /// intentionally kept inside the folder adapter; using a path here keeps
  /// the rclone repository location stable across Google Drive, OneDrive and
  /// Dropbox.
  ///
  /// A null path selects the provider root.
  Future<void> selectFolder(String? parentPath) async {
    _log('selectFolder parentPath=$parentPath');
    try {
      await _completeFolderSelection(parentPath);
    } catch (e, st) {
      _log('selectFolder failed error=$e');
      _showFolderPicker(
        detail:
            'Select where to store the backup on '
            '${_providerDisplayName(_pendingProvider ?? '')}.',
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

    final provider = _pendingProvider;
    if (provider == null || _pendingTokens?.accessToken.isEmpty != false) {
      _showFolderPicker(
        actionError: 'Cloud session expired. Start the sign-in flow again.',
      );
      return;
    }

    _log('createFolder name=$normalizedName provider=$provider');
    _showFolderPicker(
      detail:
          'Creating "$normalizedName" on '
          '${_providerDisplayName(provider)}.',
      isBusy: true,
    );

    try {
      final folders = ref.read(cloudFolderRepositoryProvider(provider));
      final folder = await _runWithPendingCloudSession(
        (accessToken) => folders.createFolder(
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

  // --------------------------------------------------------------------------
  // Internal: listen for deep-link callback
  // --------------------------------------------------------------------------

  void _listenForDeepLink() {
    _log('Subscribing to app-links deep-link stream');
    _linkSub?.cancel();
    _linkSub = AppLinks().uriLinkStream.listen(
      _onDeepLink,
      onError: (Object e, StackTrace st) {
        _log('Deep-link stream error: $e');
        state = AsyncError(e, st);
      },
    );
  }

  void _onDeepLink(Uri uri) {
    // The query holds the authorization code: log scheme and path only.
    _log('Deep-link callback received ${uri.scheme}://${uri.host}${uri.path}');
    if (!OAuthConstants.isNativeCallback(uri)) {
      _log('Ignoring unrelated deep-link callback uri=$uri');
      return;
    }

    _linkSub?.cancel();
    _linkSub = null;

    final error = uri.queryParameters['error'];
    if (error != null) {
      state = AsyncError(
        Exception(
          'OAuth error from provider: $error '
          '(${uri.queryParameters['error_description'] ?? ''})',
        ),
        StackTrace.current,
      );
      return;
    }

    final returnedState = uri.queryParameters['state'];
    if (_pendingState != null && returnedState != _pendingState) {
      state = AsyncError(
        Exception('OAuth state mismatch — possible CSRF attempt'),
        StackTrace.current,
      );
      return;
    }

    final code = uri.queryParameters['code'];
    if (code == null || code.isEmpty) {
      state = AsyncError(
        Exception('OAuth callback missing authorization code'),
        StackTrace.current,
      );
      return;
    }

    _log(
      'Deep-link callback validated state=${_mask(returnedState)} '
      'code=${_mask(code)}',
    );
    _setProgress(
      OAuthStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the callback and exchanging the authorization code.',
    );
    unawaited(_exchangeCode(code, returnedState: returnedState));
  }

  Future<int> _startLoopbackServer({
    List<int> preferredPorts = const <int>[],
    bool allowFallbackPort = true,
  }) async {
    final server = await startOAuthLoopbackServer(
      callbackPath: OAuthConstants.localhostCallbackPath,
      onCallback: _handleLoopbackCallback,
      preferredPorts: preferredPorts,
      allowFallbackPort: allowFallbackPort,
    );

    _loopbackServer = server;
    _log(
      'Loopback HTTP server bound to '
      'localhost:${server.port} (tried ${preferredPorts.join(', ')})',
    );
    return server.port;
  }

  Future<void> _handleLoopbackCallback(Uri uri) async {
    // The query holds the authorization code: log the path only.
    _log('Loopback callback received path=${uri.path}');
    _closeLoopbackServer();
    _log('Loopback callback handled; server closed');

    final error = uri.queryParameters['error'];
    if (error != null) {
      state = AsyncError(
        Exception(
          'OAuth error from provider: $error '
          '(${uri.queryParameters['error_description'] ?? ''})',
        ),
        StackTrace.current,
      );
      return;
    }

    final returnedState = uri.queryParameters['state'];
    if (_pendingState != null && returnedState != _pendingState) {
      state = AsyncError(
        Exception('OAuth state mismatch — possible CSRF attempt'),
        StackTrace.current,
      );
      return;
    }

    final code = uri.queryParameters['code'];
    if (code == null || code.isEmpty) {
      state = AsyncError(
        Exception('OAuth callback missing authorization code'),
        StackTrace.current,
      );
      return;
    }

    _log(
      'Loopback callback validated state=${_mask(returnedState)} '
      'code=${_mask(code)}',
    );
    _setProgress(
      OAuthStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the browser callback and exchanging the authorization code.',
    );
    unawaited(_exchangeCode(code, returnedState: returnedState));
  }

  void _closeLoopbackServer() {
    if (_loopbackServer != null) {
      _log('Closing loopback server resources');
    }
    final server = _loopbackServer;
    _loopbackServer = null;
    if (server != null) {
      unawaited(server.close());
    }
  }

  Future<void> _exchangeCode(String code, {String? returnedState}) async {
    _log(
      'Starting token exchange provider=$_pendingProvider '
      'redirectUri=$_pendingRedirectUri code=${_mask(code)}',
    );
    _setProgress(
      OAuthStep.exchangingToken,
      title: 'Getting cloud credentials',
      detail: 'Exchanging the authorization code for cloud access tokens.',
    );

    try {
      final effectiveState = returnedState ?? _pendingState;
      if (effectiveState == null || effectiveState.isEmpty) {
        throw Exception(
          'OAuth session state is missing. Start the sign-in flow again.',
        );
      }

      final service = ref.read(oAuthServiceProvider);
      final tokens = await service.exchangeCode(
        provider: _pendingProvider!,
        code: code,
        state: effectiveState,
      );
      _pendingTokens = tokens;
      await _clearPendingWebSession();

      _log(
        'Token exchange complete provider=$_pendingProvider '
        'hasRefresh=${tokens.refreshToken?.isNotEmpty == true} '
        'expiresAt=${tokens.expiresAt}',
      );

      final reconnectRepository = _pendingReconnectRepository;

      if (_pendingProvider == 'google') {
        if (reconnectRepository != null) {
          final reconnectConfig = service.withTokensOnRcloneConfig(
            _pendingRcloneConfig ??
                service.buildRcloneConfig(provider: 'google', tokens: tokens),
            tokens,
          );
          await _completeReconnect(reconnectConfig);
          return;
        }
        _log('Building Google rclone config');
        _setProgress(
          OAuthStep.creatingRemoteConfig,
          title: 'Preparing Google Drive connection',
          detail: 'Building the local connection profile for Google Drive.',
        );
        final config = service.buildRcloneConfig(
          provider: 'google',
          tokens: tokens,
        );
        await _fetchFoldersAndPrompt(config, tokens.accessToken);
        return;
      }

      if (_pendingProvider == 'onedrive') {
        if (reconnectRepository != null) {
          var reconnectConfig = service.withTokensOnRcloneConfig(
            _pendingRcloneConfig ??
                service.buildRcloneConfig(provider: 'onedrive', tokens: tokens),
            tokens,
          );
          if ((reconnectConfig['drive_id']?.trim().isEmpty ?? true) ||
              (reconnectConfig['drive_type']?.trim().isEmpty ?? true)) {
            final driveInfo = await service.fetchOneDriveInfo(
              tokens.accessToken,
            );
            reconnectConfig = {
              ...reconnectConfig,
              if (reconnectConfig['drive_id']?.trim().isNotEmpty != true)
                'drive_id': driveInfo.driveId,
              if (reconnectConfig['drive_type']?.trim().isNotEmpty != true)
                'drive_type': driveInfo.driveType,
            };
          }
          await _completeReconnect(reconnectConfig);
          return;
        }
        _log('Fetching OneDrive drive metadata');
        _setProgress(
          OAuthStep.fetchingCloudMetadata,
          title: 'Reading OneDrive details',
          detail: 'Loading drive metadata required to finish the OneDrive connection.',
        );
        final driveInfo = await service.fetchOneDriveInfo(tokens.accessToken);
        _setProgress(
          OAuthStep.creatingRemoteConfig,
          title: 'Preparing OneDrive connection',
          detail: 'Building the local connection profile for OneDrive.',
        );
        final config = service.buildRcloneConfig(
          provider: 'onedrive',
          tokens: tokens,
          driveId: driveInfo.driveId,
          driveType: driveInfo.driveType,
        );
        await _fetchFoldersAndPrompt(config, tokens.accessToken);
        return;
      }

      if (_pendingProvider == 'dropbox') {
        if (reconnectRepository != null) {
          final reconnectConfig = service.withTokensOnRcloneConfig(
            _pendingRcloneConfig ??
                service.buildRcloneConfig(provider: 'dropbox', tokens: tokens),
            tokens,
          );
          await _completeReconnect(reconnectConfig);
          return;
        }
        _log('Building Dropbox rclone config');
        _setProgress(
          OAuthStep.creatingRemoteConfig,
          title: 'Preparing Dropbox connection',
          detail: 'Building the local connection profile for Dropbox.',
        );
        final config = service.buildRcloneConfig(
          provider: 'dropbox',
          tokens: tokens,
        );
        await _fetchFoldersAndPrompt(config, tokens.accessToken);
        return;
      }

      throw StateError(
        'Unexpected provider in OAuth callback: $_pendingProvider',
      );
    } catch (e, st) {
      _log('Token exchange flow failed provider=$_pendingProvider error=$e');
      await _clearPendingWebSession();
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Internal: fetch cloud folders and present picker
  // --------------------------------------------------------------------------

  Future<void> _fetchFoldersAndPrompt(
    Map<String, String> config,
    String _,
  ) async {
    final provider = _pendingProvider!;
    _pendingRcloneConfig = config;

    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Loading your folders',
      detail:
          'Fetching top-level folders from ${_providerDisplayName(provider)} so you can choose where to create the repository.',
    );

    try {
      final repository = ref.read(cloudFolderRepositoryProvider(provider));
      final folders = await _runWithPendingCloudSession(
        (accessToken) => repository.listFolders(accessToken: accessToken),
      );

      _pendingFolders = folders;
      _log('Fetched ${folders.length} folders for provider=$provider');

      _showFolderPicker();
    } catch (e, st) {
      _log('Folder fetch failed for provider=$provider error=$e');
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Internal: R2 helpers
  // --------------------------------------------------------------------------

  Future<void> _registerR2WithApiToken({
    required String apiToken,
    required String accountId,
    required String bucketName,
  }) async {
    final service = ref.read(oAuthServiceProvider);
    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Getting R2 credentials',
      detail: 'Creating temporary bucket credentials for Cloudflare R2.',
    );
    final creds = await service.createR2Credentials(
      apiToken: apiToken,
      accountId: accountId,
      bucketName: bucketName,
    );
    final config = service.buildRcloneConfig(
      provider: 'cloudflare',
      tokens: const OAuthTokens(accessToken: ''),
      r2AccessKey: creds.accessKeyId,
      r2SecretKey: creds.secretAccessKey,
      r2AccountId: accountId,
      r2SessionToken: creds.sessionToken,
    );
    _setProgress(
      OAuthStep.creatingRemoteConfig,
      title: 'Preparing Cloudflare R2 connection',
      detail: 'Building the local connection profile for the selected bucket.',
    );
    await _registerRemote(config, bucketName: bucketName);
  }

  // --------------------------------------------------------------------------
  // Internal: core logic — write rclone config + init repo (for Cloudflare)
  // --------------------------------------------------------------------------

  Future<void> _registerRemote(
    Map<String, String> rcloneConfig, {
    String? bucketName,
  }) async {
    _log(
      'Registering remote provider=$_pendingProvider bucketName=$bucketName',
    );
    _setProgress(
      OAuthStep.registeringRemote,
      title: 'Connecting cloud backend',
      detail: 'Writing the cloud remote configuration locally so rclone can use it.',
    );

    final provider = _pendingProvider!;
    final password = _pendingPassword!;
    final rawPath = _pendingPath ?? '';

    final remoteName =
        '${provider}_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}';

    final effectivePath = (provider == 'cloudflare' && bucketName != null)
        ? bucketName
        : rawPath;

    try {
      _log('Writing rclone config remoteName=$remoteName path=$effectivePath');
      final repository = ref.read(ffiRepositoryProvider);
      await repository.registerRemote(remoteName, rcloneConfig);

      _setProgress(
        OAuthStep.initializingRepository,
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

      _log('OAuth flow completed successfully remoteName=$remoteName');

      _mirrorToServer(
        provider: provider,
        remoteName: remoteName,
        rcloneConfig: rcloneConfig,
        repository: repositoryConfig,
      );
    } catch (e, st) {
      _log('Remote registration failed provider=$provider error=$e');
      state = AsyncError(e, st);
    }
  }

  Future<void> _completeReconnect(Map<String, String> rcloneConfig) async {
    final reconnectRepository = _pendingReconnectRepository;
    if (reconnectRepository == null) {
      throw StateError('No repository is pending reconnect.');
    }

    final provider = _pendingProvider!;
    final password = _pendingPassword ?? reconnectRepository.password;
    final remoteName = reconnectRepository.remoteName.trim();
    final path = reconnectRepository.path.trim();
    final repository = ref.read(ffiRepositoryProvider);
    final repositorySessionFacade = ref.read(
      selectedRepositorySessionFacadeProvider,
    );

    _setProgress(
      OAuthStep.registeringRemote,
      title: 'Updating cloud connection',
      detail: 'Writing the refreshed cloud credentials locally.',
    );
    await repository.registerRemote(remoteName, rcloneConfig);

    _setProgress(
      OAuthStep.initializingRepository,
      title: 'Verifying backup access',
      detail: 'Reconnecting to the existing backup and verifying access.',
    );
    final session = await repositorySessionFacade.connectRepository(
      reconnectRepository,
      serializedRemoteConfig: jsonEncode(rcloneConfig),
    );
    if (password.trim().isNotEmpty) {
      await session.ffiRepository.check(password);
    }

    final repositoryConfig = await _persistRepositoryConfig(
      remoteName: remoteName,
      path: path,
      password: password,
      rcloneConfig: rcloneConfig,
      connectedExistingRepository: true,
      doneTitle: 'Cloud account reconnected',
      doneDetail: 'The cloud account was reconnected. You can continue on the same repository.',
      savingDetail: 'Saving the refreshed cloud credentials locally so reconnect is not needed again after restart.',
      existingRepository: reconnectRepository,
    );

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: rcloneConfig,
      repository: repositoryConfig,
    );
  }

  void _mirrorToServer({
    required String provider,
    required String remoteName,
    required Map<String, String> rcloneConfig,
    required RepositoryConfig repository,
  }) {
    final accessToken = _pendingTokens?.accessToken ?? '';
    final refreshToken = _pendingTokens?.refreshToken ?? '';
    Future(() async {
      try {
        final syncPreferences = await ref
            .read(syncPreferencesServiceProvider)
            .getSettings();
        if (!syncPreferences.syncOnConfigurationChange) {
          return;
        }

        final syncService = ref.read(syncClientServiceProvider);
        if (!syncService.isLoggedIn) return;

        await syncService.storeOAuthCredentials(
          provider: provider,
          remoteName: remoteName,
          rcloneConfig: jsonEncode(rcloneConfig),
          oauthToken: accessToken,
          refreshToken: refreshToken,
          repositoryName: repository.name,
          repositoryPath: repository.path,
          repositoryType: repository.type,
        );
      } catch (e) {
        // ignore: avoid_print
        debugPrint('[OAuthController] sync mirror failed (ignored): $e');
      }
    });
  }

  // --------------------------------------------------------------------------
  // Public API: cancel
  // --------------------------------------------------------------------------

  void cancel() {
    unawaited(_clearPendingWebSession());
    _reset();
    state = const AsyncData(OAuthProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Internal helpers
  // --------------------------------------------------------------------------

  List<({String accountId, String bucketName})> get pendingBuckets =>
      List.unmodifiable(_pendingBuckets);

  /// Folders fetched from the active OAuth-backed cloud provider.
  List<CloudFolder> get pendingFolders => List.unmodifiable(_pendingFolders);

  /// The repo name the user typed (used as the folder name to create).
  String get pendingRepoName => _pendingPath ?? 'restic-backups';

  Future<void> _savePendingWebSession() async {
    if (!kIsWeb ||
        _pendingProvider == null ||
        _pendingPassword == null ||
        _pendingPath == null) {
      return;
    }

    await ref
        .read(pendingOAuthSessionServiceProvider)
        .save(
          PendingOAuthSession(
            provider: _pendingProvider!,
            password: _pendingPassword!,
            path: _pendingPath!,
            reconnectRepositoryId: _pendingReconnectRepository?.id,
            useCustomProviderCredentials: _pendingUseCustomProviderCredentials,
            clientIdHint: _pendingClientIdHint,
          ),
        );
  }

  Future<void> _clearPendingWebSession() async {
    if (!kIsWeb) {
      return;
    }
    await ref.read(pendingOAuthSessionServiceProvider).clear();
  }

  String _providerDisplayName(String provider) {
    return switch (provider) {
      'google' => 'Google Drive',
      'onedrive' => 'OneDrive',
      'dropbox' => 'Dropbox',
      'cloudflare' => 'Cloudflare R2',
      _ => provider,
    };
  }

  void _reset() {
    _log('Resetting OAuth controller state');
    _linkSub?.cancel();
    _linkSub = null;
    _closeLoopbackServer();
    _pendingState = null;
    _pendingProvider = null;
    _pendingPassword = null;
    _pendingPath = null;
    _pendingRedirectUri = null;
    _pendingTokens = null;
    _pendingCfApiToken = null;
    _pendingUseCustomProviderCredentials = false;
    _pendingClientIdHint = null;
    _pendingBuckets = [];
    _pendingFolders = [];
    _pendingRcloneConfig = null;
    _pendingReconnectRepository = null;
  }

  void _setProgress(
    OAuthStep step, {
    required String title,
    required String detail,
    bool isBusy = false,
    String? actionError,
  }) {
    final provider = _pendingProvider ?? '';
    state = AsyncData(
      OAuthProgressState(
        step: step,
        provider: provider,
        title: title,
        detail: detail,
        currentStage: _currentStageFor(step, provider),
        totalStages: _totalStagesFor(provider),
        isBusy: isBusy,
        actionError: actionError,
      ),
    );
  }

  void _showFolderPicker({
    String? detail,
    bool isBusy = false,
    String? actionError,
  }) {
    final provider = _pendingProvider ?? '';
    _setProgress(
      OAuthStep.selectFolder,
      title: 'Choose a folder',
      detail:
          detail ??
          'Select where to store the backup on '
              '${_providerDisplayName(provider)}.',
      isBusy: isBusy,
      actionError: actionError,
    );
  }

  Future<void> _completeFolderSelection(String? parentPath) async {
    _showFolderPicker(
      detail:
          'Connecting to ${_providerDisplayName(_pendingProvider ?? '')} '
          'and preparing the repository.',
      isBusy: true,
    );

    final config = _pendingRcloneConfig;
    if (config == null) throw StateError('No rclone config pending');

    final provider = _pendingProvider!;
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
    _log('OAuth flow completed successfully remoteName=$remoteName');

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: config,
      repository: repositoryConfig,
    );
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
      if (!_isExistingRepositoryError(error)) {
        rethrow;
      }

      _log(
        'Repository already exists; validating credentials '
        'remoteName=$remoteName path=$path',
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
    RepositoryConfig? existingRepository,
    String savingDetail = 'Storing the backup configuration locally so it is available on restart.',
  }) async {
    _setProgress(
      OAuthStep.savingRepository,
      title: connectedExistingRepository
          ? 'Saving existing backup'
          : 'Saving backup settings',
      detail: connectedExistingRepository
          ? 'The existing backup was verified and is being stored locally.'
          : savingDetail,
    );

    final repoConfig =
        existingRepository?.copyWith(
          path: path,
          password: existingRepository.password.isNotEmpty
              ? existingRepository.password
              : password,
          rcloneConfig: jsonEncode(rcloneConfig),
          remoteName: remoteName,
        ) ??
        RepositoryConfig(
          id: const Uuid().v4(),
          name: '$remoteName:$path',
          path: path,
          password: password,
          rcloneConfig: jsonEncode(rcloneConfig),
          type: 'rclone',
          remoteName: remoteName,
        );
    await ref.read(repositoryConfigServiceProvider).addRepository(repoConfig);

    _log('Repository config stored remoteName=$remoteName');

    _setProgress(OAuthStep.done, title: doneTitle, detail: doneDetail);
    return repoConfig;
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

  int _currentStageFor(OAuthStep step, String provider) {
    switch (step) {
      case OAuthStep.idle:
        return 0;
      case OAuthStep.connecting:
        return 1;
      case OAuthStep.launching:
        return 1;
      case OAuthStep.waitingForBrowser:
        return 2;
      case OAuthStep.receivingCallback:
      case OAuthStep.exchangingToken:
        return 3;
      case OAuthStep.fetchingCloudMetadata:
        return 4;
      case OAuthStep.creatingRemoteConfig:
      case OAuthStep.selectBucket:
        return provider == 'cloudflare' ? 4 : 5;
      case OAuthStep.registeringRemote:
        return provider == 'cloudflare' ? 5 : 6;
      case OAuthStep.selectFolder:
        return 7;
      case OAuthStep.initializingRepository:
        if (provider == 'cloudflare') return 6;
        return 8;
      case OAuthStep.savingRepository:
        if (provider == 'cloudflare') return 7;
        return 9;
      case OAuthStep.finalizing:
      case OAuthStep.done:
        return _totalStagesFor(provider);
      case OAuthStep.error:
        return 0;
    }
  }

  int _totalStagesFor(String provider) {
    if (provider == 'cloudflare') return 7;
    return 9; // includes selectFolder step
  }
}
