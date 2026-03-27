import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/oauth/oauth_constants.dart';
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
  launching,
  waitingForBrowser,
  receivingCallback,
  exchangingToken,
  fetchingCloudMetadata,
  creatingRemoteConfig,
  selectBucket,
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

  const OAuthProgressState({
    required this.step,
    required this.provider,
    required this.title,
    required this.detail,
    required this.currentStage,
    required this.totalStages,
  });

  const OAuthProgressState.idle()
      : step = OAuthStep.idle,
        provider = '',
        title = '',
        detail = '',
        currentStage = 0,
        totalStages = 0;
}

// ============================================================================
// CONTROLLER
// ============================================================================

@riverpod
class OAuthController extends _$OAuthController {
  StreamSubscription<Uri>? _linkSub;
  HttpServer? _loopbackServer;
  StreamSubscription<HttpRequest>? _loopbackSub;

  void _log(String message) {
    debugPrint('[OAuthController] $message');
  }

  String _mask(String? value, {int visible = 8}) {
    if (value == null || value.isEmpty) return '<empty>';
    if (value.length <= visible) return value;
    return '${value.substring(0, visible)}...';
  }

  // State held between async steps
  String? _pendingState;
  String? _pendingPkceVerifier;
  String? _pendingProvider;
  String? _pendingPassword;
  String? _pendingPath;
  String? _pendingRedirectUri;
  OAuthTokens? _pendingTokens;
  String? _pendingCfApiToken;  // Cloudflare guided

  // R2 bucket options populated before OAuthStep.selectBucket
  List<({String accountId, String bucketName})> _pendingBuckets = [];

  @override
  AsyncValue<OAuthProgressState> build() =>
      const AsyncData(OAuthProgressState.idle());

  // --------------------------------------------------------------------------
  // Public API: start OAuth flow (Google / OneDrive / Cloudflare OAuth)
  // --------------------------------------------------------------------------

  /// Opens the system browser for the given [provider] and starts listening
  /// for the deep-link callback.  Everything runs on-device; the sync server
  /// is never touched at this stage.
  Future<void> startOAuth({
    required String provider,
    required String password,
    required String path,
  }) async {
    _log('startOAuth provider=$provider path=$path');
    _reset();

    _pendingProvider = provider;
    _pendingPassword = password;
    _pendingPath = path;
    _setProgress(
      OAuthStep.launching,
      title: 'Preparing secure sign-in',
      detail: 'Opening the provider authorization page and setting up the callback.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      int? loopbackPort;
      if (provider == 'google') {
        loopbackPort = await _startLoopbackServer();
        _log('Loopback server started for google on port=$loopbackPort');
      }

      final (:url, :state, :pkceVerifier, :redirectUri) =
          service.buildAuthUrl(provider, loopbackPort: loopbackPort);
      _pendingState = state;
      _pendingPkceVerifier = pkceVerifier;
      _pendingRedirectUri = redirectUri;

      _log('OAuth prepared provider=$provider redirectUri=$redirectUri '
          'state=${_mask(state)} verifier=${_mask(pkceVerifier)}');

      final launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      _log('Browser launch result for provider=$provider launched=$launched');
      if (!launched) throw Exception('Could not open browser');

      _setProgress(
        OAuthStep.waitingForBrowser,
        title: 'Waiting for browser sign-in',
        detail: 'Finish authorizing $provider in your browser. This window will update automatically.',
      );
      if (provider != 'google') {
        _log('Listening for deep-link callback for provider=$provider');
        _listenForDeepLink();
      } else {
        _log('Waiting for loopback callback for provider=google');
      }
    } catch (e, st) {
      _log('startOAuth failed for provider=$provider error=$e');
      _closeLoopbackServer();
        state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: start Cloudflare guided (static S3 key) flow
  // --------------------------------------------------------------------------

  /// For Cloudflare R2 when no OAuth client ID is configured.
  /// The API token is used to list buckets; the user then calls [selectBucket].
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
        // Skip bucket selection when there is only one bucket.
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

  /// Direct path for Cloudflare R2 static S3 keys (Account ID + Key + Secret).
  /// No browser, no API calls — builds the rclone config and writes it to disk.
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
  // Public API: bucket selection (R2 OAuth or guided)
  // --------------------------------------------------------------------------

  /// Selects an R2 bucket after [OAuthStep.selectBucket] is entered.
  Future<void> selectBucket(String bucketName) async {
    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Preparing cloud access',
      detail: 'Creating temporary credentials for the selected bucket.',
    );

    try {
      // Cloudflare OAuth flow: exchange OAuth tokens for S3 credentials.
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
        // Cloudflare Marketplace OAuth path (future).
        // apiToken would need to come from the token exchange.
        throw UnimplementedError(
            'Cloudflare Marketplace OAuth bucket selection not yet implemented');
      }
    } catch (e, st) {
      state = AsyncError(e, st);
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
    // Only handle our own scheme and host.
    if (uri.scheme != 'restic' || uri.host != 'oauth') {
      _log('Ignoring unrelated deep-link callback uri=$uri');
      return;
    }

    _linkSub?.cancel();
    _linkSub = null;

    final error = uri.queryParameters['error'];
    if (error != null) {
      state = AsyncError(
        Exception('OAuth error from provider: $error '
            '(${uri.queryParameters['error_description'] ?? ''})'),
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

    _log('Deep-link callback validated state=${_mask(returnedState)} '
        'code=${_mask(code)}');
    _setProgress(
      OAuthStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the callback and exchanging the authorization code.',
    );
    _exchangeCode(code);
  }

  Future<int> _startLoopbackServer() async {
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );

    _loopbackServer = server;
    _loopbackSub?.cancel();
    _loopbackSub = server.listen(_handleLoopbackRequest);
    _log('Loopback HTTP server bound to '
        '${server.address.address}:${server.port}');
    return server.port;
  }

  Future<void> _handleLoopbackRequest(HttpRequest request) async {
    final uri = request.uri;
    _log('Loopback request method=${request.method} uri=$uri');
    if (uri.path != OAuthConstants.localhostCallbackPath) {
      _log('Ignoring loopback request with unexpected path=${uri.path}');
      request.response
        ..statusCode = HttpStatus.notFound
        ..headers.contentType = ContentType.html
        ..write('<html><body>Not found.</body></html>');
      await request.response.close();
      return;
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..write('<html><body>You can close this window and return to the app.</body></html>');
    await request.response.close();

    _closeLoopbackServer();
    _log('Loopback callback response sent; server closed');

    final error = uri.queryParameters['error'];
    if (error != null) {
      state = AsyncError(
        Exception('OAuth error from provider: $error '
            '(${uri.queryParameters['error_description'] ?? ''})'),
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

    _log('Loopback callback validated state=${_mask(returnedState)} '
        'code=${_mask(code)}');
    _setProgress(
      OAuthStep.receivingCallback,
      title: 'Authorization received',
      detail: 'Verifying the browser callback and exchanging the authorization code.',
    );
    unawaited(_exchangeCode(code));
  }

  void _closeLoopbackServer() {
    if (_loopbackServer != null || _loopbackSub != null) {
      _log('Closing loopback server resources');
    }
    unawaited(_loopbackSub?.cancel());
    _loopbackSub = null;
    unawaited(_loopbackServer?.close(force: true));
    _loopbackServer = null;
  }

  Future<void> _exchangeCode(String code) async {
    _log('Starting token exchange provider=$_pendingProvider '
        'redirectUri=$_pendingRedirectUri code=${_mask(code)}');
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

      _log('Token exchange complete provider=$_pendingProvider '
          'hasRefresh=${tokens.refreshToken?.isNotEmpty == true} '
          'expiresAt=${tokens.expiresAt}');

      switch (_pendingProvider) {
        case 'google':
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
          await _registerRemote(config);

        case 'onedrive':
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
          await _registerRemote(config);

        default:
          throw StateError('Unexpected provider in OAuth callback: $_pendingProvider');
      }
    } catch (e, st) {
      _log('Token exchange flow failed provider=$_pendingProvider error=$e');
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
      tokens: const OAuthTokens(accessToken: ''), // static keys; no OAuth token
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
  // Internal: core logic — write rclone config locally then optionally mirror
  // --------------------------------------------------------------------------

  Future<void> _registerRemote(
    Map<String, String> rcloneConfig, {
    String? bucketName,
  }) async {
    _log('Registering remote provider=$_pendingProvider bucketName=$bucketName');
    _setProgress(
      OAuthStep.registeringRemote,
      title: 'Connecting cloud backend',
      detail: 'Writing the cloud remote configuration locally so rclone can use it.',
    );

    final provider = _pendingProvider!;
    final password = _pendingPassword!;
    final rawPath = _pendingPath ?? '';

    // remoteName = '<provider>_<first-8-chars-of-uuid>'
    final remoteName =
        '${provider}_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}';

    // For R2 the path is the bucket name; for others it is what the user typed.
    final effectivePath = (provider == 'cloudflare' && bucketName != null)
        ? bucketName
        : rawPath;

    try {
      _log('Writing rclone config remoteName=$remoteName path=$effectivePath');
      // ── 1. Write rclone config to disk via FFI ──────────────────────────────
      await ref
          .read(ffiRepositoryProvider)
          .registerRemote(remoteName, rcloneConfig);

      _setProgress(
        OAuthStep.initializingRepository,
        title: 'Creating encrypted repository',
        detail: 'Initializing the restic repository on the cloud destination.',
      );
      _log('Initializing restic repository remoteName=$remoteName '
        'path=$effectivePath');
      await ref
        .read(ffiRepositoryProvider)
        .initRepository(remoteName, effectivePath, password);
      _log('Restic repository initialized remoteName=$remoteName');

      _setProgress(
        OAuthStep.savingRepository,
        title: 'Saving repository settings',
        detail: 'Storing the repository configuration locally so it is available on restart.',
      );

      // ── 2. Persist RepositoryConfig locally ───────────────────────────────
      final config = RepositoryConfig(
        id: const Uuid().v4(),
        name: '$remoteName:$effectivePath',
        path: effectivePath,
        password: password,
        rcloneConfig: jsonEncode(rcloneConfig),
        type: 'rclone',
        remoteName: remoteName,
      );
      await ref
          .read(repositoryConfigServiceProvider)
          .addRepository(config);

        _log('Repository config stored remoteName=$remoteName');

      _setProgress(
        OAuthStep.finalizing,
        title: 'Finalizing connection',
        detail: 'Repository setup is complete. Opening the dashboard next.',
      );

      // ── 3. LOCAL WRITE COMPLETE ───────────────────────────────────────────
      _setProgress(
        OAuthStep.done,
        title: 'Cloud repository ready',
        detail: 'The connection succeeded and the repository is available to use.',
      );
      _log('OAuth flow completed successfully remoteName=$remoteName');

      // ── 4. Optional fire-and-forget mirror to sync server ───────────────────
      //    Failure here is logged and silently discarded; the user is already
      //    on the Dashboard before this even completes.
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

  void _mirrorToServer({
    required String provider,
    required String remoteName,
    required Map<String, String> rcloneConfig,
  }) {
    // Wrapped in unawaited-style: intentionally not awaited.
    Future(() async {
      try {
        final syncService = ref.read(syncClientServiceProvider);
        if (!syncService.isLoggedIn) return;

        await syncService.storeOAuthCredentials(
          provider: provider,
          remoteName: remoteName,
          // Note: in a production implementation, encrypt before sending.
          // Here we JSON-encode the config map as the "encrypted" payload.
          encryptedRcloneConfig: _encodeForMirror(rcloneConfig),
          encryptedOAuthToken: _encodeForMirror(
              {'access_token': _pendingTokens?.accessToken ?? ''}),
          encryptedRefreshToken: _encodeForMirror(
              {'refresh_token': _pendingTokens?.refreshToken ?? ''}),
        );
      } catch (e) {
        // Silently log; never surface to the user.
        // ignore: avoid_print
        print('[OAuthController] sync mirror failed (ignored): $e');
      }
    });
  }

  String _encodeForMirror(Map<String, dynamic> data) {
    // TODO: replace with proper device-key encryption before shipping.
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

  /// Returns the bucket list held during [OAuthStep.selectBucket].
  List<({String accountId, String bucketName})> get pendingBuckets =>
      List.unmodifiable(_pendingBuckets);

  void _reset() {
    _log('Resetting OAuth controller state');
    _linkSub?.cancel();
    _linkSub = null;
    _closeLoopbackServer();
    _pendingState = null;
    _pendingPkceVerifier = null;
    _pendingProvider = null;
    _pendingPassword = null;
    _pendingPath = null;
    _pendingRedirectUri = null;
    _pendingTokens = null;
    _pendingCfApiToken = null;
    _pendingBuckets = [];
  }

  void _setProgress(
    OAuthStep step, {
    required String title,
    required String detail,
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
      ),
    );
  }

  int _currentStageFor(OAuthStep step, String provider) {
    switch (step) {
      case OAuthStep.idle:
        return 0;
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
      case OAuthStep.initializingRepository:
        return provider == 'cloudflare' ? 6 : 7;
      case OAuthStep.savingRepository:
        return provider == 'cloudflare' ? 7 : 8;
      case OAuthStep.finalizing:
      case OAuthStep.done:
        return _totalStagesFor(provider);
      case OAuthStep.error:
        return 0;
    }
  }

  int _totalStagesFor(String provider) {
    if (provider == 'cloudflare') {
      return 7;
    }
    return 8;
  }
}
