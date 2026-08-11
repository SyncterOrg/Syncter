import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/oauth/oauth_constants.dart';
import '../../../core/oauth/oauth_loopback_server.dart';
import '../../auth/data/sync_client_service.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../setup/data/pending_oauth_session_service.dart';
import '../../setup/data/oauth_service.dart';
import '../data/connection_service.dart';
import '../domain/connection.dart';

part 'connect_controller.g.dart';

// ============================================================================
// STATE
// ============================================================================

enum ConnectStep {
  idle,
  connecting,
  launching,
  waitingForBrowser,
  receivingCallback,
  exchangingToken,
  fetchingCloudMetadata,
  creatingRemoteConfig,
  selectBucket,
  savingConnection,
  done,
  error,
}

class ConnectProgressState {
  final ConnectStep step;
  final String provider;
  final String title;
  final String detail;
  final int currentStage;
  final int totalStages;
  final bool isBusy;
  final String? actionError;
  final String? resultConnectionId;

  const ConnectProgressState({
    required this.step,
    required this.provider,
    required this.title,
    required this.detail,
    required this.currentStage,
    required this.totalStages,
    this.isBusy = false,
    this.actionError,
    this.resultConnectionId,
  });

  const ConnectProgressState.idle()
    : step = ConnectStep.idle,
      provider = '',
      title = '',
      detail = '',
      currentStage = 0,
      totalStages = 0,
      isBusy = false,
      actionError = null,
      resultConnectionId = null;
}

// ============================================================================
// CONTROLLER
// ============================================================================

@riverpod
class ConnectController extends _$ConnectController {
  StreamSubscription<Uri>? _linkSub;
  OAuthLoopbackServer? _loopbackServer;

  String? _pendingState;
  String? _pendingProvider;
  String? _pendingRedirectUri;
  OAuthTokens? _pendingTokens;
  String? _pendingCfApiToken;
  Map<String, String>? _pendingRcloneConfig;
  List<({String accountId, String bucketName})> _pendingBuckets = [];
  bool _pendingUseCustomProviderCredentials = false;
  String? _pendingClientIdHint;
  String? _pendingReconnectConnectionId;

  void _log(String message) {
    debugPrint('[ConnectController] $message');
  }

  String _mask(String? value, {int visible = 8}) {
    if (value == null || value.isEmpty) return '<empty>';
    if (value.length <= visible) return value;
    return '${value.substring(0, visible)}...';
  }

  @override
  AsyncValue<ConnectProgressState> build() {
    ref.onDispose(() {
      _linkSub?.cancel();
      _loopbackServer?.close();
    });
    return const AsyncData(ConnectProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Token helpers
  // --------------------------------------------------------------------------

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

  // --------------------------------------------------------------------------
  // Public API: start OAuth flow
  // --------------------------------------------------------------------------

  bool _usesLoopbackCallback(String provider) {
    return provider == 'google' || provider == 'dropbox';
  }

  Future<void> startOAuth({
    required String provider,
    bool useCustomProviderCredentials = false,
    String? clientIdHint,
    String? reconnectConnectionId,
    Map<String, String>? existingRcloneConfig,
  }) async {
    _log('startOAuth provider=$provider');
    _reset();

    final effectiveClientIdHint = clientIdHint?.trim().isNotEmpty == true
        ? clientIdHint!.trim()
        : existingRcloneConfig?['client_id']?.trim();

    _pendingProvider = provider;
    _pendingUseCustomProviderCredentials = useCustomProviderCredentials;
    _pendingClientIdHint = effectiveClientIdHint;
    _pendingReconnectConnectionId = reconnectConnectionId;
    _pendingRcloneConfig = existingRcloneConfig;

    _setProgress(
      ConnectStep.connecting,
      title: reconnectConnectionId == null
          ? 'Connecting to ${_providerDisplayName(provider)}'
          : 'Reconnecting ${_providerDisplayName(provider)}',
      detail: reconnectConnectionId == null
          ? 'Preparing the secure sign-in flow. Your browser will open shortly.'
          : 'Preparing a secure re-authorization flow.',
    );

    await Future.delayed(const Duration(milliseconds: 500));

    _setProgress(
      ConnectStep.launching,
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
        ConnectStep.waitingForBrowser,
        title: reconnectConnectionId == null
            ? 'Waiting for browser sign-in'
            : 'Waiting for browser re-authorization',
        detail: 'Finish authorizing ${_providerDisplayName(provider)} in your browser.',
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

  // --------------------------------------------------------------------------
  // Public API: start reconnect
  // --------------------------------------------------------------------------

  Future<void> startReconnect({
    required String connectionId,
  }) async {
    final connectionService = ref.read(connectionServiceProvider);
    final connection = await connectionService.getConnection(connectionId);
    if (connection == null) {
      throw Exception('Connection not found: $connectionId');
    }

    final decoded = jsonDecode(connection.rcloneConfig);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Stored connection configuration is invalid.');
    }

    final existingConfig = <String, String>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value == null) continue;
      existingConfig[entry.key] = value.toString();
    }

    final service = ref.read(oAuthServiceProvider);
    final provider = service.providerForRcloneConfig(existingConfig);
    if (provider != 'google' &&
        provider != 'onedrive' &&
        provider != 'dropbox') {
      throw Exception(
        'Reconnect is currently available for Google Drive, OneDrive, and Dropbox connections only.',
      );
    }

    await startOAuth(
      provider: provider!,
      reconnectConnectionId: connectionId,
      existingRcloneConfig: existingConfig,
      clientIdHint: existingConfig['client_id'],
    );
  }

  // --------------------------------------------------------------------------
  // Public API: Cloudflare R2 guided flow
  // --------------------------------------------------------------------------

  Future<void> startCloudflareGuided({
    required String apiToken,
  }) async {
    _reset();

    _pendingProvider = 'cloudflare';
    _pendingCfApiToken = apiToken;

    _setProgress(
      ConnectStep.connecting,
      title: 'Connecting to Cloudflare R2',
      detail: 'Validating your API token and preparing the connection.',
    );
    await Future.delayed(const Duration(milliseconds: 400));

    _setProgress(
      ConnectStep.fetchingCloudMetadata,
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
        await _saveR2Connection(
          accountId: bucket.accountId,
          bucketName: bucket.bucketName,
        );
      } else {
        _setProgress(
          ConnectStep.selectBucket,
          title: 'Choose a bucket',
          detail: 'Select which R2 bucket to connect to.',
        );
      }
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }

  Future<void> selectR2Bucket(String bucketName) async {
    _setProgress(
      ConnectStep.fetchingCloudMetadata,
      title: 'Preparing cloud access',
      detail: 'Creating temporary credentials for the selected bucket.',
    );

    try {
      final entry = _pendingBuckets.firstWhere(
        (b) => b.bucketName == bucketName,
        orElse: () => throw Exception('Bucket not found: $bucketName'),
      );
      await _saveR2Connection(
        accountId: entry.accountId,
        bucketName: bucketName,
      );
    } catch (e, st) {
      state = AsyncError(e, st);
    }
  }

  Future<void> _saveR2Connection({
    required String accountId,
    required String bucketName,
  }) async {
    final apiToken = _pendingCfApiToken!;
    final service = ref.read(oAuthServiceProvider);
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

    await _saveConnection(
      provider: 'cloudflare',
      rcloneConfig: config,
      displayName: 'Cloudflare R2 — $bucketName',
    );
  }

  // --------------------------------------------------------------------------
  // Public API: static config (manual backends)
  // --------------------------------------------------------------------------

  Future<Connection> startWithStaticConfig({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
  }) async {
    _reset();
    _pendingProvider = provider;
    return _saveConnection(
      provider: provider,
      rcloneConfig: rcloneConfig,
      displayName: displayName,
    );
  }

  // --------------------------------------------------------------------------
  // Public API: resume from web callback
  // --------------------------------------------------------------------------

  Future<void> resumeFromWebCallback(Uri uri) async {
    if (!kIsWeb) return;

    final hasOAuthParams =
        uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (!hasOAuthParams) return;

    final pending = await ref.read(pendingOAuthSessionServiceProvider).load();
    if (pending == null) return;

    _reset();
    _pendingProvider = pending.provider;
    _pendingUseCustomProviderCredentials = pending.useCustomProviderCredentials;
    _pendingClientIdHint = pending.clientIdHint;
    _pendingRedirectUri = ref
        .read(oAuthServiceProvider)
        .redirectUriForProvider(pending.provider);
    _pendingReconnectConnectionId = pending.reconnectRepositoryId;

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
      ConnectStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the callback and exchanging the authorization code.',
    );
    await _exchangeCode(code, returnedState: returnedState);
  }

  // --------------------------------------------------------------------------
  // Public API: cancel
  // --------------------------------------------------------------------------

  void cancel() {
    unawaited(_clearPendingWebSession());
    _reset();
    state = const AsyncData(ConnectProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public getters for UI
  // --------------------------------------------------------------------------

  List<({String accountId, String bucketName})> get pendingBuckets =>
      List.unmodifiable(_pendingBuckets);

  // --------------------------------------------------------------------------
  // Deep-link handling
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
      ConnectStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the callback and exchanging the authorization code.',
    );
    unawaited(_exchangeCode(code, returnedState: returnedState));
  }

  Future<int> _startLoopbackServer() async {
    final server = await startOAuthLoopbackServer(
      callbackPath: OAuthConstants.localhostCallbackPath,
      onCallback: _handleLoopbackCallback,
    );

    _loopbackServer = server;
    _log('Loopback HTTP server bound to 127.0.0.1:${server.port}');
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
      ConnectStep.receivingCallback,
      title: 'Authorization received',
      detail:
          'Verifying the browser callback and exchanging the authorization code.',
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

  // --------------------------------------------------------------------------
  // Token exchange — branches by provider, saves Connection
  // --------------------------------------------------------------------------

  Future<void> _exchangeCode(String code, {String? returnedState}) async {
    _log(
      'Starting token exchange provider=$_pendingProvider '
      'redirectUri=$_pendingRedirectUri code=${_mask(code)}',
    );
    _setProgress(
      ConnectStep.exchangingToken,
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

      final provider = _pendingProvider!;
      final reconnectConnectionId = _pendingReconnectConnectionId;

      if (provider == 'google') {
        if (reconnectConnectionId != null) {
          final reconnectConfig = service.withTokensOnRcloneConfig(
            _pendingRcloneConfig ??
                service.buildRcloneConfig(provider: 'google', tokens: tokens),
            tokens,
          );
          await _saveConnection(
            provider: provider,
            rcloneConfig: reconnectConfig,
            displayName: 'Google Drive',
            existingConnectionId: reconnectConnectionId,
          );
          return;
        }
        _setProgress(
          ConnectStep.creatingRemoteConfig,
          title: 'Preparing Google Drive connection',
          detail: 'Building the local connection profile.',
        );
        final config = service.buildRcloneConfig(
          provider: 'google',
          tokens: tokens,
        );
        await _saveConnection(
          provider: provider,
          rcloneConfig: config,
          displayName: 'Google Drive',
          accessToken: tokens.accessToken,
        );
        return;
      }

      if (provider == 'onedrive') {
        if (reconnectConnectionId != null) {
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
          await _saveConnection(
            provider: provider,
            rcloneConfig: reconnectConfig,
            displayName: 'Microsoft OneDrive',
            existingConnectionId: reconnectConnectionId,
          );
          return;
        }
        _setProgress(
          ConnectStep.fetchingCloudMetadata,
          title: 'Reading OneDrive details',
          detail: 'Loading drive metadata for the OneDrive connection.',
        );
        final driveInfo = await service.fetchOneDriveInfo(tokens.accessToken);
        _setProgress(
          ConnectStep.creatingRemoteConfig,
          title: 'Preparing OneDrive connection',
          detail: 'Building the local connection profile.',
        );
        final config = service.buildRcloneConfig(
          provider: 'onedrive',
          tokens: tokens,
          driveId: driveInfo.driveId,
          driveType: driveInfo.driveType,
        );
        await _saveConnection(
          provider: provider,
          rcloneConfig: config,
          displayName: 'Microsoft OneDrive',
        );
        return;
      }

      if (provider == 'dropbox') {
        if (reconnectConnectionId != null) {
          final reconnectConfig = service.withTokensOnRcloneConfig(
            _pendingRcloneConfig ??
                service.buildRcloneConfig(provider: 'dropbox', tokens: tokens),
            tokens,
          );
          await _saveConnection(
            provider: provider,
            rcloneConfig: reconnectConfig,
            displayName: 'Dropbox',
            existingConnectionId: reconnectConnectionId,
          );
          return;
        }
        _setProgress(
          ConnectStep.creatingRemoteConfig,
          title: 'Preparing Dropbox connection',
          detail: 'Building the local connection profile.',
        );
        final config = service.buildRcloneConfig(
          provider: 'dropbox',
          tokens: tokens,
        );
        await _saveConnection(
          provider: provider,
          rcloneConfig: config,
          displayName: 'Dropbox',
        );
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
  // Save as Connection
  // --------------------------------------------------------------------------

  Future<Connection> _saveConnection({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
    String? existingConnectionId,
    String? accessToken,
  }) async {
    _setProgress(
      ConnectStep.savingConnection,
      title: 'Saving connection',
      detail: 'Storing the cloud connection profile.',
    );

    final connectionService = ref.read(connectionServiceProvider);
    final now = DateTime.now();
    final refreshToken = _pendingTokens?.refreshToken;

    final connection = Connection(
      id: existingConnectionId ?? const Uuid().v4(),
      provider: provider,
      displayName: displayName,
      rcloneConfig: jsonEncode(rcloneConfig),
      refreshToken: refreshToken,
      tokenExpiresAt: _pendingTokens?.expiresAt != null
          ? _pendingTokens!.expiresAt!
          : null,
      createdAt: existingConnectionId != null ? now : now,
      updatedAt: now,
    );

    await connectionService.addOrUpdateConnection(connection);
    _log('Connection saved id=${connection.id} provider=$provider');

    _mirrorToServer(provider: provider, rcloneConfig: rcloneConfig, connection: connection);

    _setProgress(
      ConnectStep.done,
      title: 'Connected',
      detail: '$displayName is connected and ready.',
      resultConnectionId: connection.id,
    );

    return connection;
  }

  void _mirrorToServer({
    required String provider,
    required Map<String, String> rcloneConfig,
    required Connection connection,
  }) {
    final accessToken = _pendingTokens?.accessToken ?? '';
    final refreshToken = _pendingTokens?.refreshToken ?? '';
    Future(() async {
      try {
        final syncPreferences = await ref
            .read(syncPreferencesServiceProvider)
            .getSettings();
        if (!syncPreferences.syncOnConfigurationChange) return;

        final syncService = ref.read(syncClientServiceProvider);
        if (!syncService.isLoggedIn) return;

        await syncService.storeOAuthCredentials(
          provider: provider,
          remoteName: connection.id,
          rcloneConfig: jsonEncode(rcloneConfig),
          oauthToken: accessToken,
          refreshToken: refreshToken,
          repositoryName: connection.displayName,
          repositoryPath: '',
          repositoryType: 'connection',
          repositoryPassword: '',
        );
      } catch (e) {
        debugPrint('[ConnectController] sync mirror failed (ignored): $e');
      }
    });
  }

  // --------------------------------------------------------------------------
  // Web session helpers
  // --------------------------------------------------------------------------

  Future<void> _savePendingWebSession() async {
    if (!kIsWeb || _pendingProvider == null) return;

    await ref.read(pendingOAuthSessionServiceProvider).save(
          PendingOAuthSession(
            provider: _pendingProvider!,
            password: '',
            path: '',
            reconnectRepositoryId: _pendingReconnectConnectionId,
            useCustomProviderCredentials: _pendingUseCustomProviderCredentials,
            clientIdHint: _pendingClientIdHint,
          ),
        );
  }

  Future<void> _clearPendingWebSession() async {
    if (!kIsWeb) return;
    await ref.read(pendingOAuthSessionServiceProvider).clear();
  }

  // --------------------------------------------------------------------------
  // Helpers
  // --------------------------------------------------------------------------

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
    _log('Resetting ConnectController state');
    _linkSub?.cancel();
    _linkSub = null;
    _closeLoopbackServer();
    _pendingState = null;
    _pendingProvider = null;
    _pendingRedirectUri = null;
    _pendingTokens = null;
    _pendingCfApiToken = null;
    _pendingRcloneConfig = null;
    _pendingBuckets = [];
    _pendingUseCustomProviderCredentials = false;
    _pendingClientIdHint = null;
    _pendingReconnectConnectionId = null;
  }

  void _setProgress(
    ConnectStep step, {
    required String title,
    required String detail,
    bool isBusy = false,
    String? actionError,
    String? resultConnectionId,
  }) {
    final provider = _pendingProvider ?? '';
    state = AsyncData(
      ConnectProgressState(
        step: step,
        provider: provider,
        title: title,
        detail: detail,
        currentStage: _currentStageFor(step, provider),
        totalStages: _totalStagesFor(provider),
        isBusy: isBusy,
        actionError: actionError,
        resultConnectionId: resultConnectionId,
      ),
    );
  }

  int _currentStageFor(ConnectStep step, String provider) {
    switch (step) {
      case ConnectStep.idle:
        return 0;
      case ConnectStep.connecting:
        return 1;
      case ConnectStep.launching:
        return 1;
      case ConnectStep.waitingForBrowser:
        return 2;
      case ConnectStep.receivingCallback:
      case ConnectStep.exchangingToken:
        return 3;
      case ConnectStep.fetchingCloudMetadata:
        return 4;
      case ConnectStep.creatingRemoteConfig:
      case ConnectStep.selectBucket:
        return provider == 'cloudflare' ? 4 : 5;
      case ConnectStep.savingConnection:
        return provider == 'cloudflare' ? 5 : 6;
      case ConnectStep.done:
        return _totalStagesFor(provider);
      case ConnectStep.error:
        return 0;
    }
  }

  int _totalStagesFor(String provider) {
    if (provider == 'cloudflare') return 5;
    return 6;
  }
}
