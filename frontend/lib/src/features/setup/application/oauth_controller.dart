import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/oauth/oauth_constants.dart';
import '../../../core/oauth/oauth_loopback_server.dart';
import '../../../core/ffi/repository.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/oauth_service.dart';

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

// A folder entry returned by a cloud provider picker.
class CloudFolder {
  final String id;
  final String name;

  const CloudFolder({required this.id, required this.name});
}

class PendingWebOAuthState {
  final String provider;
  final String state;
  final String pkceVerifier;
  final String password;
  final String path;
  final String redirectUri;
  final String? reconnectRepositoryId;
  final Map<String, String>? rcloneConfig;

  const PendingWebOAuthState({
    required this.provider,
    required this.state,
    required this.pkceVerifier,
    required this.password,
    required this.path,
    required this.redirectUri,
    this.reconnectRepositoryId,
    this.rcloneConfig,
  });

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'state': state,
    'pkceVerifier': pkceVerifier,
    'password': password,
    'path': path,
    'redirectUri': redirectUri,
    'reconnectRepositoryId': reconnectRepositoryId,
    'rcloneConfig': rcloneConfig,
  };

  factory PendingWebOAuthState.fromJson(Map<String, dynamic> json) {
    final rawConfig = json['rcloneConfig'];
    final rcloneConfig = rawConfig is Map
        ? rawConfig.map(
            (key, value) => MapEntry(
              key.toString(),
              value?.toString() ?? '',
            ),
          )
        : null;

    return PendingWebOAuthState(
      provider: json['provider'] as String? ?? '',
      state: json['state'] as String? ?? '',
      pkceVerifier: json['pkceVerifier'] as String? ?? '',
      password: json['password'] as String? ?? '',
      path: json['path'] as String? ?? '',
      redirectUri: json['redirectUri'] as String? ?? '',
      reconnectRepositoryId: json['reconnectRepositoryId'] as String?,
      rcloneConfig: rcloneConfig?.cast<String, String>(),
    );
  }
}

// ============================================================================
// CONTROLLER
// ============================================================================

@riverpod
class OAuthController extends _$OAuthController {
  static const _pendingWebOAuthStorageKey = 'pending_web_oauth';

  StreamSubscription<Uri>? _linkSub;
  OAuthLoopbackServer? _loopbackServer;
  final FlutterSecureStorage _webOAuthStorage = const FlutterSecureStorage();
  bool _checkedWebCallback = false;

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
      throw Exception('Cloud session expired. Reconnect the account and try again.');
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
  String? _pendingPkceVerifier;
  String? _pendingProvider;
  String? _pendingPassword;
  String? _pendingPath; // repo name / folder name for OAuth providers
  String? _pendingRedirectUri;
  OAuthTokens? _pendingTokens;
  String? _pendingCfApiToken; // Cloudflare guided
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
      _linkSub = null;
      _closeLoopbackServer();
    });

    if (kIsWeb && !_checkedWebCallback) {
      _checkedWebCallback = true;
      unawaited(_resumeWebCallbackIfNeeded());
    }

    return const AsyncData(OAuthProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public API: start OAuth flow (Google / OneDrive / Dropbox)
  // --------------------------------------------------------------------------

  bool _usesLoopbackCallback(String provider) {
    return provider == 'google' || provider == 'dropbox';
  }

  String _webRedirectUri() {
    final base = Uri.base;
    return base.replace(query: '', fragment: '').toString();
  }

  Future<void> _persistPendingWebOAuth() async {
    final provider = _pendingProvider;
    final oauthState = _pendingState;
    final pkceVerifier = _pendingPkceVerifier;
    final password = _pendingPassword;
    final path = _pendingPath;
    final redirectUri = _pendingRedirectUri;

    if (provider == null ||
        oauthState == null ||
        pkceVerifier == null ||
        password == null ||
        path == null ||
        redirectUri == null) {
      throw StateError('Web OAuth state is incomplete and cannot be persisted.');
    }

    final payload = PendingWebOAuthState(
      provider: provider,
      state: oauthState,
      pkceVerifier: pkceVerifier,
      password: password,
      path: path,
      redirectUri: redirectUri,
      reconnectRepositoryId: _pendingReconnectRepository?.id,
      rcloneConfig: _pendingRcloneConfig,
    );

    await _webOAuthStorage.write(
      key: _pendingWebOAuthStorageKey,
      value: jsonEncode(payload.toJson()),
    );
    _log('Persisted pending web OAuth state for provider=$provider');
  }

  Future<void> _clearPendingWebOAuth() async {
    await _webOAuthStorage.delete(key: _pendingWebOAuthStorageKey);
  }

  Future<void> _resumeWebCallbackIfNeeded() async {
    final uri = Uri.base;
    final hasCallbackPayload =
        uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (!hasCallbackPayload) {
      return;
    }

    try {
      final raw = await _webOAuthStorage.read(key: _pendingWebOAuthStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        throw Exception(
          'The browser returned an OAuth callback, but the pending sign-in state was not found. Start the connection again.',
        );
      }

      final decoded = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final pending = PendingWebOAuthState.fromJson(decoded);
      if (pending.provider.isEmpty ||
          pending.state.isEmpty ||
          pending.pkceVerifier.isEmpty ||
          pending.redirectUri.isEmpty) {
        throw Exception('The saved browser sign-in state is incomplete.');
      }

      RepositoryConfig? reconnectRepository;
      final reconnectRepositoryId = pending.reconnectRepositoryId?.trim();
      if (reconnectRepositoryId != null && reconnectRepositoryId.isNotEmpty) {
        reconnectRepository = await ref
            .read(repositoryConfigServiceProvider)
            .getRepository(reconnectRepositoryId);
        if (reconnectRepository == null) {
          throw Exception(
            'The repository waiting for reconnect could not be found anymore.',
          );
        }
      }

      _pendingProvider = pending.provider;
      _pendingState = pending.state;
      _pendingPkceVerifier = pending.pkceVerifier;
      _pendingPassword = pending.password;
      _pendingPath = pending.path;
      _pendingRedirectUri = pending.redirectUri;
      _pendingRcloneConfig = pending.rcloneConfig;
      _pendingReconnectRepository = reconnectRepository;
      await _clearPendingWebOAuth();

      final error = uri.queryParameters['error'];
      if (error != null) {
        throw Exception(
          'OAuth error from provider: $error '
          '(${uri.queryParameters['error_description'] ?? ''})',
        );
      }

      final returnedState = uri.queryParameters['state'];
      if (returnedState != _pendingState) {
        throw Exception('OAuth state mismatch — possible CSRF attempt');
      }

      final code = uri.queryParameters['code'];
      if (code == null || code.isEmpty) {
        throw Exception('OAuth callback missing authorization code');
      }

      _log(
        'Resuming web OAuth callback provider=$_pendingProvider '
        'state=${_mask(returnedState)} code=${_mask(code)}',
      );
      _setProgress(
        OAuthStep.receivingCallback,
        title: 'Authorization received',
        detail:
            'Verifying the browser callback and exchanging the authorization code.',
      );
      await _exchangeCode(code);
    } catch (e, st) {
      _log('Web OAuth callback resume failed error=$e');
      state = AsyncError(e, st);
    }
  }

  Future<void> startOAuth({
    required String provider,
    required String password,
    required String path,
    RepositoryConfig? reconnectRepository,
    Map<String, String>? existingRcloneConfig,
  }) async {
    _log('startOAuth provider=$provider path=$path');
    _reset();

    _pendingProvider = provider;
    _pendingPassword = password;
    _pendingPath = path;
    _pendingReconnectRepository = reconnectRepository;
    _pendingRcloneConfig = existingRcloneConfig;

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

    // Brief pause so the user sees the connecting screen
    await Future.delayed(const Duration(milliseconds: 500));

    _setProgress(
      OAuthStep.launching,
      title: 'Preparing secure sign-in',
      detail:
          'Opening the provider authorization page and setting up the callback.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      int? loopbackPort;
      if (_usesLoopbackCallback(provider)) {
        loopbackPort = await _startLoopbackServer();
        _log('Loopback server started for $provider on port=$loopbackPort');
      }

      final (:url, :state, :pkceVerifier, :redirectUri) = service.buildAuthUrl(
        provider,
        loopbackPort: loopbackPort,
        redirectUriOverride: kIsWeb ? _webRedirectUri() : null,
      );
      _pendingState = state;
      _pendingPkceVerifier = pkceVerifier;
      _pendingRedirectUri = redirectUri;

      if (kIsWeb) {
        await _persistPendingWebOAuth();
      }

      _log(
        'OAuth prepared provider=$provider redirectUri=$redirectUri '
        'state=${_mask(state)} verifier=${_mask(pkceVerifier)}',
      );

      final launched = await launchUrl(
        Uri.parse(url),
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );
      _log('Browser launch result for provider=$provider launched=$launched');
      if (!launched) throw Exception('Could not open browser');

      _setProgress(
        OAuthStep.waitingForBrowser,
        title: reconnectRepository == null
          ? 'Waiting for browser sign-in'
          : 'Waiting for browser re-authorization',
        detail: kIsWeb
            ? reconnectRepository == null
                ? 'Finish authorizing ${_providerDisplayName(provider)} in this tab. The app will resume automatically after the provider redirects back.'
                : 'Finish re-authorizing ${_providerDisplayName(provider)} in this tab. The app will resume automatically after the provider redirects back.'
            : reconnectRepository == null
                ? 'Finish authorizing ${_providerDisplayName(provider)} in your browser. This window will update automatically.'
                : 'Finish re-authorizing ${_providerDisplayName(provider)} in your browser. This window will update automatically.',
      );
      if (kIsWeb) {
        _log('Waiting for browser redirect callback for provider=$provider');
      } else if (!_usesLoopbackCallback(provider)) {
        _log('Listening for deep-link callback for provider=$provider');
        _listenForDeepLink();
      } else {
        _log('Waiting for loopback callback for provider=$provider');
      }
    } catch (e, st) {
      _log('startOAuth failed for provider=$provider error=$e');
      _closeLoopbackServer();
      if (kIsWeb) {
        unawaited(_clearPendingWebOAuth());
      }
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
        'This repository has no stored cloud configuration to reconnect.',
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
    if (provider != 'google' && provider != 'onedrive' && provider != 'dropbox') {
      throw Exception(
        'Reconnect is currently available for Google Drive, OneDrive, and Dropbox repositories only.',
      );
    }

    await startOAuth(
      provider: provider!,
      password: password,
      path: repository.path,
      reconnectRepository: repository,
      existingRcloneConfig: existingConfig,
    );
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
    await Future.delayed(const Duration(milliseconds: 400));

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
  /// [parentId] is null for root.
  Future<void> selectFolder(String? parentId) async {
    _log('selectFolder parentId=$parentId');
    try {
      await _completeFolderSelection(parentId);
    } catch (e, st) {
      _log('selectFolder failed error=$e');
      _showFolderPicker(
        detail:
            'Select where to store the repository on '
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
      final service = ref.read(oAuthServiceProvider);
      final folder = switch (provider) {
        'google' => await _runWithPendingCloudSession(
          (accessToken) => service.createGoogleDriveFolder(
            accessToken,
            normalizedName,
          ),
        ),
        'onedrive' => await _runWithPendingCloudSession(
          (accessToken) => service.createOneDriveFolder(
            accessToken,
            normalizedName,
          ),
        ),
        'dropbox' => await _runWithPendingCloudSession(
          (accessToken) => service.createDropboxFolder(
            accessToken,
            normalizedName,
          ),
        ),
        _ => throw StateError(
          'Folder creation is not supported for provider: $provider',
        ),
      };

      _pendingFolders = [..._pendingFolders, folder]
        ..sort(
          (left, right) =>
              left.name.toLowerCase().compareTo(right.name.toLowerCase()),
        );
      _log('Created folder id=${folder.id} name=${folder.name}');

      await _completeFolderSelection(folder.id);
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
    _log('Deep-link callback received uri=$uri');
    if (uri.scheme != 'restic' || uri.host != 'oauth') {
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
    if (returnedState != _pendingState) {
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
    _exchangeCode(code);
  }

  Future<int> _startLoopbackServer() async {
    final server = await startOAuthLoopbackServer(
      callbackPath: OAuthConstants.localhostCallbackPath,
      onCallback: _handleLoopbackCallback,
    );

    _loopbackServer = server;
    _log(
      'Loopback HTTP server bound to '
      '127.0.0.1:${server.port}',
    );
    return server.port;
  }

  Future<void> _handleLoopbackCallback(Uri uri) async {
    _log('Loopback callback received uri=$uri');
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
    if (returnedState != _pendingState) {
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
      detail:
          'Verifying the browser callback and exchanging the authorization code.',
    );
    unawaited(_exchangeCode(code));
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

  Future<void> _exchangeCode(String code) async {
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
      final service = ref.read(oAuthServiceProvider);
      final tokens = await service.exchangeCode(
        provider: _pendingProvider!,
        code: code,
        pkceVerifier: _pendingPkceVerifier!,
        redirectUri: _pendingRedirectUri!,
      );
      _pendingTokens = tokens;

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
                service.buildRcloneConfig(
                  provider: 'google',
                  tokens: tokens,
                ),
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
                service.buildRcloneConfig(
                  provider: 'onedrive',
                  tokens: tokens,
                ),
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
          detail:
              'Loading drive metadata required to finish the OneDrive connection.',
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
                service.buildRcloneConfig(
                  provider: 'dropbox',
                  tokens: tokens,
                ),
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
      final service = ref.read(oAuthServiceProvider);
      List<CloudFolder> folders;

      if (provider == 'google') {
        folders = await _runWithPendingCloudSession(
          service.listGoogleDriveFolders,
        );
      } else if (provider == 'onedrive') {
        folders = await _runWithPendingCloudSession(
          service.listOneDriveFolders,
        );
      } else if (provider == 'dropbox') {
        folders = await _runWithPendingCloudSession(
          service.listDropboxFolders,
        );
      } else {
        folders = [];
      }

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
      detail:
          'Writing the cloud remote configuration locally so rclone can use it.',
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
        title: 'Creating encrypted repository',
        detail: 'Initializing the restic repository on the cloud destination.',
      );

      final connectedExistingRepository = await _initializeOrConnectRepository(
        repository: repository,
        remoteName: remoteName,
        path: effectivePath,
        password: password,
      );

      await _persistRepositoryConfig(
        remoteName: remoteName,
        path: effectivePath,
        password: password,
        rcloneConfig: rcloneConfig,
        connectedExistingRepository: connectedExistingRepository,
        doneTitle: 'Cloud repository ready',
        doneDetail: connectedExistingRepository
            ? 'The existing repository was connected and is ready to use.'
            : 'The connection succeeded and the repository is available to use.',
      );

      _log('OAuth flow completed successfully remoteName=$remoteName');

      _mirrorToServer(
        provider: provider,
        remoteName: remoteName,
        rcloneConfig: rcloneConfig,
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

    _setProgress(
      OAuthStep.registeringRemote,
      title: 'Updating cloud connection',
      detail: 'Writing the refreshed cloud credentials locally.',
    );
    await repository.registerRemote(remoteName, rcloneConfig);

    _setProgress(
      OAuthStep.initializingRepository,
      title: 'Verifying repository access',
      detail: 'Reconnecting to the existing repository and verifying access.',
    );
    await repository.connectWithStoredConfig(
      remoteName,
      path,
      serializedRemoteConfig: jsonEncode(rcloneConfig),
    );
    if (password.trim().isNotEmpty) {
      await repository.check(password);
    }

    await _persistRepositoryConfig(
      remoteName: remoteName,
      path: path,
      password: password,
      rcloneConfig: rcloneConfig,
      connectedExistingRepository: true,
      doneTitle: 'Cloud account reconnected',
      doneDetail:
          'The cloud account was reconnected. You can continue on the same repository.',
      savingDetail:
          'Saving the refreshed cloud credentials locally so reconnect is not needed again after restart.',
      existingRepository: reconnectRepository,
    );

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: rcloneConfig,
    );
  }

  void _mirrorToServer({
    required String provider,
    required String remoteName,
    required Map<String, String> rcloneConfig,
  }) {
    final accessToken = _pendingTokens?.accessToken ?? '';
    final refreshToken = _pendingTokens?.refreshToken ?? '';
    Future(() async {
      try {
        final syncService = ref.read(syncClientServiceProvider);
        if (!syncService.isLoggedIn) return;

        await syncService.storeOAuthCredentials(
          provider: provider,
          remoteName: remoteName,
          encryptedRcloneConfig: _encodeForMirror(rcloneConfig),
          encryptedOAuthToken: _encodeForMirror({'access_token': accessToken}),
          encryptedRefreshToken: _encodeForMirror({
            'refresh_token': refreshToken,
          }),
        );
      } catch (e) {
        // ignore: avoid_print
        print('[OAuthController] sync mirror failed (ignored): $e');
      }
    });
  }

  String _encodeForMirror(Map<String, dynamic> data) {
    return jsonEncode(data);
  }

  // --------------------------------------------------------------------------
  // Public API: cancel
  // --------------------------------------------------------------------------

  void cancel() {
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
    if (kIsWeb) {
      unawaited(_clearPendingWebOAuth());
    }
    _pendingState = null;
    _pendingPkceVerifier = null;
    _pendingProvider = null;
    _pendingPassword = null;
    _pendingPath = null;
    _pendingRedirectUri = null;
    _pendingTokens = null;
    _pendingCfApiToken = null;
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
          'Select where to store the repository on '
              '${_providerDisplayName(provider)}.',
      isBusy: isBusy,
      actionError: actionError,
    );
  }

  Future<void> _completeFolderSelection(String? parentId) async {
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

    await _persistRepositoryConfig(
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
    _log('OAuth flow completed successfully remoteName=$remoteName');

    _mirrorToServer(
      provider: provider,
      remoteName: remoteName,
      rcloneConfig: config,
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
      await repository.connect(remoteName, path);
      await repository.check(password);
      _log('Existing repository connected successfully remoteName=$remoteName');
      return true;
    }
  }

  Future<void> _persistRepositoryConfig({
    required String remoteName,
    required String path,
    required String password,
    required Map<String, String> rcloneConfig,
    required bool connectedExistingRepository,
    required String doneTitle,
    required String doneDetail,
    RepositoryConfig? existingRepository,
    String savingDetail =
        'Storing the repository configuration locally so it is available on restart.',
  }) async {
    _setProgress(
      OAuthStep.savingRepository,
      title: connectedExistingRepository
          ? 'Saving existing repository'
          : 'Saving repository settings',
      detail: connectedExistingRepository
          ? 'The existing repository was verified and is being stored locally.'
          : savingDetail,
    );

    final repoConfig = existingRepository?.copyWith(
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
  }

  bool _isExistingRepositoryError(Object error) {
    return error is FfiException &&
        error.code == 'INIT_ERROR' &&
        error.message.toLowerCase().contains(
          'repository already contains keys',
        );
  }

  String _describeError(Object error) {
    if (error is FfiException) {
      return error.message;
    }
    return error.toString();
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
