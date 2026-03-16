import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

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
  exchangingToken,
  selectBucket,
  registeringRemote,
  done,
  error,
}

// ============================================================================
// CONTROLLER
// ============================================================================

@riverpod
class OAuthController extends _$OAuthController {
  StreamSubscription<Uri>? _linkSub;

  // State held between async steps
  String? _pendingState;
  String? _pendingPkceVerifier;
  String? _pendingProvider;
  String? _pendingPassword;
  String? _pendingPath;
  OAuthTokens? _pendingTokens;
  String? _pendingCfApiToken;  // Cloudflare guided

  // R2 bucket options populated before OAuthStep.selectBucket
  List<({String accountId, String bucketName})> _pendingBuckets = [];

  @override
  AsyncValue<OAuthStep> build() => const AsyncData(OAuthStep.idle);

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
    _reset();
    state = const AsyncData(OAuthStep.launching);

    _pendingProvider = provider;
    _pendingPassword = password;
    _pendingPath = path;

    try {
      final service = ref.read(oAuthServiceProvider);
      final (:url, :state, :pkceVerifier) = service.buildAuthUrl(provider);
      _pendingState = state;
      _pendingPkceVerifier = pkceVerifier;

      final launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!launched) throw Exception('Could not open browser');

      this.state = const AsyncData(OAuthStep.waitingForBrowser);
      _listenForDeepLink();
    } catch (e, st) {
      this.state = AsyncError(e, st);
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
    state = const AsyncData(OAuthStep.exchangingToken);

    _pendingProvider = 'cloudflare';
    _pendingPassword = password;
    _pendingPath = path;
    _pendingCfApiToken = apiToken;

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
        state = const AsyncData(OAuthStep.selectBucket);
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
    state = const AsyncData(OAuthStep.registeringRemote);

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
    _linkSub?.cancel();
    _linkSub = AppLinks().uriLinkStream.listen(
      _onDeepLink,
      onError: (Object e, StackTrace st) =>
          state = AsyncError(e, st),
    );
  }

  void _onDeepLink(Uri uri) {
    // Only handle our own scheme and host.
    if (uri.scheme != 'restic' || uri.host != 'oauth') return;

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

    _exchangeCode(code);
  }

  Future<void> _exchangeCode(String code) async {
    state = const AsyncData(OAuthStep.exchangingToken);

    try {
      final service = ref.read(oAuthServiceProvider);
      final tokens = await service.exchangeCode(
        provider: _pendingProvider!,
        code: code,
        pkceVerifier: _pendingPkceVerifier!,
      );
      _pendingTokens = tokens;

      switch (_pendingProvider) {
        case 'google':
          final config = service.buildRcloneConfig(
            provider: 'google',
            tokens: tokens,
          );
          await _registerRemote(config);

        case 'onedrive':
          final driveInfo = await service.fetchOneDriveInfo(tokens.accessToken);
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
    await _registerRemote(config, bucketName: bucketName);
  }

  // --------------------------------------------------------------------------
  // Internal: core logic — write rclone config locally then optionally mirror
  // --------------------------------------------------------------------------

  Future<void> _registerRemote(
    Map<String, String> rcloneConfig, {
    String? bucketName,
  }) async {
    state = const AsyncData(OAuthStep.registeringRemote);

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
      // ── 1. Write rclone config to disk via FFI ──────────────────────────────
      await ref
          .read(ffiRepositoryProvider)
          .registerRemote(remoteName, rcloneConfig);

      // ── 2. Persist RepositoryConfig in FlutterSecureStorage ────────────────
      //    This is the authoritative local store.  App is fully operational
      //    from this point on.
      final config = RepositoryConfig(
        id: const Uuid().v4(),
        name: '$remoteName:$effectivePath',
        path: '$remoteName:$effectivePath',
        password: password,
        type: 'rclone',
      );
      await ref
          .read(repositoryConfigServiceProvider)
          .addRepository(config);

      // ── 3. LOCAL WRITE COMPLETE ─────────────────────────────────────────────
      state = const AsyncData(OAuthStep.done);

      // ── 4. Optional fire-and-forget mirror to sync server ───────────────────
      //    Failure here is logged and silently discarded; the user is already
      //    on the Dashboard before this even completes.
      _mirrorToServer(
        provider: provider,
        remoteName: remoteName,
        rcloneConfig: rcloneConfig,
      );
    } catch (e, st) {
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
    state = const AsyncData(OAuthStep.idle);
  }

  // --------------------------------------------------------------------------
  // Internal helpers
  // --------------------------------------------------------------------------

  /// Returns the bucket list held during [OAuthStep.selectBucket].
  List<({String accountId, String bucketName})> get pendingBuckets =>
      List.unmodifiable(_pendingBuckets);

  void _reset() {
    _linkSub?.cancel();
    _linkSub = null;
    _pendingState = null;
    _pendingPkceVerifier = null;
    _pendingProvider = null;
    _pendingPassword = null;
    _pendingPath = null;
    _pendingTokens = null;
    _pendingCfApiToken = null;
    _pendingBuckets = [];
  }
}
