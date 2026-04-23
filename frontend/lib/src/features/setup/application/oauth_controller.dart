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
  connecting, // shown immediately after tapping connect
  launching,
  waitingForBrowser,
  receivingCallback,
  exchangingToken,
  fetchingCloudMetadata,
  creatingRemoteConfig,
  selectBucket,
  selectFolder, // choose Drive/OneDrive parent folder
  waiting2fa, // iCloud: waiting for the 2FA code from the user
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

// A folder entry returned by Drive / OneDrive
class CloudFolder {
  final String id;
  final String name;

  const CloudFolder({required this.id, required this.name});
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

  Future<String> _ensurePendingAccessToken({bool forceRefresh = false}) async {
    final provider = _pendingProvider;
    final tokens = _pendingTokens;
    if (provider == null || tokens == null || tokens.accessToken.isEmpty) {
      throw Exception('Cloud session expired. Start the sign-in flow again.');
    }

    final service = ref.read(oAuthServiceProvider);
    final refreshToken = tokens.refreshToken?.trim();
    final canRefresh = (provider == 'google' || provider == 'onedrive') &&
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

  // iCloud-specific
  String? _pendingICloudRemoteName; // remote name registered during iCloudAuth
  String? _pendingTwoFaMessage; // Apple's 2FA prompt message

  // R2 bucket options populated before OAuthStep.selectBucket
  List<({String accountId, String bucketName})> _pendingBuckets = [];

  // Drive/OneDrive folder options populated before OAuthStep.selectFolder
  List<CloudFolder> _pendingFolders = [];

  @override
  AsyncValue<OAuthProgressState> build() =>
      const AsyncData(OAuthProgressState.idle());

  // --------------------------------------------------------------------------
  // Public API: start iCloud guided flow
  // --------------------------------------------------------------------------

  /// Starts the iCloud Drive one-click flow.
  /// [repoName] becomes the folder name inside iCloud Drive.
  Future<void> startICloudGuided({
    required String appleId,
    required String password,
    required String repoName,
    required String repoPassword,
  }) async {
    _log('startICloudGuided appleId=$appleId repoName=$repoName');
    _reset();
    _pendingProvider = 'icloud';
    _pendingPassword = repoPassword;
    _pendingPath = repoName;

    // ── Show "connecting" state immediately ──────────────────────────────────
    _setProgress(
      OAuthStep.connecting,
      title: 'Connecting to iCloud Drive',
      detail: 'Signing in to Apple services. This may take a moment.',
    );
    await Future.delayed(const Duration(milliseconds: 400));

    _setProgress(
      OAuthStep.exchangingToken,
      title: 'Authenticating with Apple',
      detail:
          'Verifying your Apple ID credentials. If 2FA is enabled, a '
          'verification code will be sent to your trusted device.',
    );

    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final remoteName =
          'icloud_${const Uuid().v4().replaceAll('-', '').substring(0, 8)}';

      final authResult = await ffi.iCloudAuth(
        remoteName: remoteName,
        appleId: appleId,
        password: password,
      );

      final status = authResult['status'] as String? ?? 'error';
      _log('iCloudAuth returned status=$status remote=$remoteName');

      if (status == 'complete') {
        await _completeICloudSetup(remoteName);
      } else if (status == 'needs_2fa') {
        final msg =
            (authResult['message'] as String?) ??
            'Apple sent a 6-digit verification code to your trusted device.';
        _pendingTwoFaMessage = msg;
        _pendingICloudRemoteName = remoteName;
        _setProgress(
          OAuthStep.waiting2fa,
          title: 'Two-Factor Authentication',
          detail: msg,
        );
      } else {
        throw Exception('Unexpected iCloud auth status: $status');
      }
    } catch (e, st) {
      _log('startICloudGuided failed error=$e');
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: submit iCloud 2FA code
  // --------------------------------------------------------------------------

  Future<void> submit2FA(String code) async {
    _log('submit2FA code_len=${code.length}');
    _setProgress(
      OAuthStep.exchangingToken,
      title: 'Verifying code',
      detail: 'Submitting your 2FA code to Apple for verification.',
    );
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      await ffi.iCloudSubmit2FA(code);
      _log('iCloudSubmit2FA succeeded');
      await _completeICloudSetup(_pendingICloudRemoteName!);
    } catch (e, st) {
      _log('submit2FA failed error=$e');
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Internal: finish iCloud repo init after successful auth
  // --------------------------------------------------------------------------

  Future<void> _completeICloudSetup(String remoteName) async {
    final repoName = _pendingPath ?? 'restic-backups';
    final password = _pendingPassword!;
    final provider = _pendingProvider!;

    _setProgress(
      OAuthStep.fetchingCloudMetadata,
      title: 'Loading your iCloud folders',
      detail:
          'Fetching top-level iCloud Drive folders so you can choose where to create the repository.',
    );

    // For iCloud the folder list comes from rclone listing the remote itself.
    // We reuse the Cloud folder picker with root-only option for simplicity;
    // rclone+iclouddrive lists top-level folders via the normal FS interface.
    // The config is already on disk from iCloudAuth, so build a minimal map.
    _pendingRcloneConfig = {
      'type': 'iclouddrive',
      // apple_id and password are already in the rclone config file on disk;
      // we include them here for the in-memory sync mirror only.
    };
    _pendingICloudRemoteName = remoteName;

    // For iCloud we skip the visual folder picker and go straight to init
    // using the repo name as the path. Users can reorganise later.
    // (A full picker would require listing via the FFI rclone FS which is
    // possible but adds complexity — tracked as a future enhancement.)
    _setProgress(
      OAuthStep.initializingRepository,
      title: 'Creating encrypted repository',
      detail: 'Initializing the restic repository in iCloud Drive.',
    );

    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final connectedExistingRepository = await _initializeOrConnectRepository(
        repository: ffi,
        remoteName: remoteName,
        path: repoName,
        password: password,
      );
      await _persistRepositoryConfig(
        remoteName: remoteName,
        path: repoName,
        password: password,
        rcloneConfig: const {'type': 'iclouddrive'},
        connectedExistingRepository: connectedExistingRepository,
        doneTitle: 'iCloud repository ready',
        doneDetail: connectedExistingRepository
            ? 'The existing iCloud repository was connected and is ready to use.'
            : 'Connected to iCloud Drive. The repository is ready to use.',
        savingDetail:
            'Storing the configuration so the repository is available on next launch.',
      );
      _log('iCloud setup complete remoteName=$remoteName');

      _mirrorToServer(
        provider: provider,
        remoteName: remoteName,
        rcloneConfig: const {'type': 'iclouddrive'},
      );
    } catch (e, st) {
      _log('_completeICloudSetup failed error=$e');
      state = AsyncError(e, st);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: start OAuth flow (Google / OneDrive / Cloudflare OAuth)
  // --------------------------------------------------------------------------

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
      if (provider == 'google') {
        loopbackPort = await _startLoopbackServer();
        _log('Loopback server started for google on port=$loopbackPort');
      }

      final (:url, :state, :pkceVerifier, :redirectUri) = service.buildAuthUrl(
        provider,
        loopbackPort: loopbackPort,
      );
      _pendingState = state;
      _pendingPkceVerifier = pkceVerifier;
      _pendingRedirectUri = redirectUri;

      _log(
        'OAuth prepared provider=$provider redirectUri=$redirectUri '
        'state=${_mask(state)} verifier=${_mask(pkceVerifier)}',
      );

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
          ? 'Finish authorizing $provider in your browser. This window will update automatically.'
          : 'Finish re-authorizing $provider in your browser. This window will update automatically.',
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
    if (provider != 'google' && provider != 'onedrive') {
      throw Exception(
        'Reconnect is currently available for Google Drive and OneDrive repositories only.',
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
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );

    _loopbackServer = server;
    _loopbackSub?.cancel();
    _loopbackSub = server.listen(_handleLoopbackRequest);
    _log(
      'Loopback HTTP server bound to '
      '${server.address.address}:${server.port}',
    );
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
      ..write(
        '<html><body>You can close this window and return to the app.</body></html>',
      );
    await request.response.close();

    _closeLoopbackServer();
    _log('Loopback callback response sent; server closed');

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
    if (_loopbackServer != null || _loopbackSub != null) {
      _log('Closing loopback server resources');
    }
    unawaited(_loopbackSub?.cancel());
    _loopbackSub = null;
    unawaited(_loopbackServer?.close(force: true));
    _loopbackServer = null;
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

      switch (_pendingProvider) {
        case 'google':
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
          // Store config then fetch folders for user to pick
          await _fetchFoldersAndPrompt(config, tokens.accessToken);

        case 'onedrive':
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

        default:
          throw StateError(
            'Unexpected provider in OAuth callback: $_pendingProvider',
          );
      }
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

  /// Folders fetched from Google Drive / OneDrive for the picker.
  List<CloudFolder> get pendingFolders => List.unmodifiable(_pendingFolders);

  /// The repo name the user typed (used as the folder name to create).
  String get pendingRepoName => _pendingPath ?? 'restic-backups';

  /// Message from Apple explaining the 2FA requirement (iCloud only).
  String get pendingTwoFaMessage =>
      _pendingTwoFaMessage ??
      'Check your trusted Apple device for a 6-digit code.';

  String _providerDisplayName(String provider) {
    switch (provider) {
      case 'google':
        return 'Google Drive';
      case 'onedrive':
        return 'OneDrive';
      case 'cloudflare':
        return 'Cloudflare R2';
      case 'icloud':
        return 'iCloud Drive';
      default:
        return provider;
    }
  }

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
    _pendingFolders = [];
    _pendingRcloneConfig = null;
    _pendingReconnectRepository = null;
    _pendingICloudRemoteName = null;
    _pendingTwoFaMessage = null;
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
        return provider == 'icloud' ? 2 : 3;
      case OAuthStep.waiting2fa:
        return 3;
      case OAuthStep.fetchingCloudMetadata:
        return provider == 'icloud' ? 3 : 4;
      case OAuthStep.creatingRemoteConfig:
      case OAuthStep.selectBucket:
        return provider == 'cloudflare' ? 4 : 5;
      case OAuthStep.registeringRemote:
        return provider == 'cloudflare' ? 5 : 6;
      case OAuthStep.selectFolder:
        return 7;
      case OAuthStep.initializingRepository:
        if (provider == 'cloudflare') return 6;
        if (provider == 'icloud') return 4;
        return 8;
      case OAuthStep.savingRepository:
        if (provider == 'cloudflare') return 7;
        if (provider == 'icloud') return 5;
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
    if (provider == 'icloud') return 5;
    return 9; // includes selectFolder step
  }
}
