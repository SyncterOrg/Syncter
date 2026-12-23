import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/config/runtime_config.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/oauth/oauth_constants.dart';
import '../../auth/data/sync_client_service.dart';

part 'oauth_service.g.dart';

// ============================================================================
// PKCE
// ============================================================================

class OAuthTokens {
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  /// The login's fields that name the app the tokens belong to.
  final Map<String, String> app;

  const OAuthTokens({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.app = const {},
  });
}

/// A sign-in with the person's own app that waits for the browser. The engine
/// finishes it at the provider; the Syncter server has no part in it.
class OwnAppSignIn {
  const OwnAppSignIn({
    required this.state,
    required this.verifier,
    required this.redirectUri,
    required this.workspaceId,
  });

  final String state;
  final String verifier;
  final String redirectUri;

  /// The workspace whose storage signs in, `''` for Personal.
  final String workspaceId;

  Map<String, String> toJson() => {
    'state': state,
    'verifier': verifier,
    'redirectUri': redirectUri,
    'workspaceId': workspaceId,
  };

  static OwnAppSignIn? fromJson(Object? json) => json is! Map
      ? null
      : OwnAppSignIn(
          state: '${json['state'] ?? ''}',
          verifier: '${json['verifier'] ?? ''}',
          redirectUri: '${json['redirectUri'] ?? ''}',
          workspaceId: '${json['workspaceId'] ?? ''}',
        );
}

/// The person's own app for a sign-in: typed now, or the saved one when
/// [clientId] is empty. [workspaceId] is the space whose storage signs in.
typedef OwnStorageApp = ({
  String clientId,
  String clientSecret,
  String workspaceId,
});

class OAuthApiException implements Exception {
  final String message;
  final bool authRejected;

  const OAuthApiException(this.message, {this.authRejected = false});

  @override
  String toString() => message;
}

// ============================================================================
// SERVICE
// ============================================================================

class OAuthService {
  final SyncClientService _syncClient;
  final FFIRepository _engine;

  OAuthService(this._syncClient, this._engine);

  void _log(String message) {
    debugPrint('[OAuthService] $message');
  }

  String _mask(String value, {int visible = 8}) {
    if (value.isEmpty) return '<empty>';
    if (value.length <= visible) return value;
    return '${value.substring(0, visible)}...';
  }

  DateTime? _expiresAtFromUnixSeconds(int? raw) {
    if (raw == null || raw <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(raw * 1000, isUtc: true);
  }

  bool _isUnauthorizedStatus(int statusCode) {
    return statusCode == 401 || statusCode == 403;
  }

  String? providerForRcloneConfig(Map<String, String> config) {
    return switch (config['type']?.trim()) {
      'drive' => 'google',
      'onedrive' => 'onedrive',
      'dropbox' => 'dropbox',
      _ => null,
    };
  }

  /// Whether the provider's answer comes back to a port on this device. The web
  /// app gets it by a page load. Windows and Linux register no `syncter://`
  /// link, so OneDrive answers on a port there too.
  static bool usesLoopbackCallback(String provider) {
    if (kIsWeb) return false;
    return switch (provider) {
      'google' || 'dropbox' => true,
      'onedrive' =>
        defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux,
      _ => false,
    };
  }

  String redirectUriForProvider(
    String provider, {
    int? loopbackPort,
    String? redirectUriOverride,
  }) {
    if (redirectUriOverride != null && redirectUriOverride.trim().isNotEmpty) {
      _log(
        'Resolved redirect URI for $provider from override: $redirectUriOverride',
      );
      return redirectUriOverride;
    }

    if (kIsWeb) {
      final redirectUri = OAuthConstants.webRedirectUriFrom(Uri.base);
      _log('Resolved web redirect URI for $provider: $redirectUri');
      return redirectUri;
    }

    if (usesLoopbackCallback(provider)) {
      if (loopbackPort == null) {
        throw ArgumentError(
          '$provider OAuth requires a loopback port for the redirect URI',
        );
      }
      final redirectUri = Uri(
        scheme: 'http',
        host: OAuthConstants.localhostCallbackHost,
        port: loopbackPort,
        path: OAuthConstants.localhostCallbackPath,
      ).toString();
      _log('Resolved redirect URI for $provider: $redirectUri');
      return redirectUri;
    }

    if (provider == 'onedrive') {
      _log(
        'Resolved redirect URI for onedrive: '
        '${OAuthConstants.nativeRedirectUri}',
      );
      return OAuthConstants.nativeRedirectUri;
    }

    throw ArgumentError('Unknown OAuth provider: $provider');
  }

  // --------------------------------------------------------------------------
  // Step 1: Build the browser URL
  // --------------------------------------------------------------------------

  /// The address to open. With [ownApp], [OwnAppSignIn] has to come back to
  /// [exchangeCode].
  Future<({String url, String state, OwnAppSignIn? own})> buildAuthUrl(
    String provider, {
    int? loopbackPort,
    String? redirectUriOverride,
    OwnStorageApp? ownApp,
  }) async {
    final redirectUri = redirectUriForProvider(
      provider,
      loopbackPort: loopbackPort,
      redirectUriOverride: redirectUriOverride,
    );
    _log(
      'Building auth URL for provider=$provider '
      'redirectUri=$redirectUri own=${ownApp != null}',
    );

    if (ownApp != null) {
      final started = await _engine.startOwnAppSignIn(
        provider: provider,
        redirectUri: redirectUri,
        workspaceId: ownApp.workspaceId,
        clientId: ownApp.clientId,
        clientSecret: ownApp.clientSecret,
      );
      return (
        url: started.url,
        state: started.state,
        own: OwnAppSignIn(
          state: started.state,
          verifier: started.verifier,
          redirectUri: redirectUri,
          workspaceId: ownApp.workspaceId,
        ),
      );
    }

    final response = await _syncClient.startOAuth(
      provider: provider,
      redirectUri: redirectUri,
    );
    _log(
      'Built backend auth URL for provider=$provider '
      'state=${_mask(response.state)}',
    );
    return (url: response.authorizationUrl, state: response.state, own: null);
  }

  // --------------------------------------------------------------------------
  // Step 2: Exchange authorization code → tokens
  // --------------------------------------------------------------------------

  Future<OAuthTokens> exchangeCode({
    required String provider,
    required String code,
    required String state,
    OwnAppSignIn? own,
  }) async {
    if (own != null) {
      final tokens = await _engine.finishOwnAppSignIn(
        provider: provider,
        redirectUri: own.redirectUri,
        workspaceId: own.workspaceId,
        code: code,
        verifier: own.verifier,
      );
      return OAuthTokens(
        accessToken: tokens['accessToken'] as String,
        refreshToken: tokens['refreshToken'] as String?,
        expiresAt: _expiresAtFromUnixSeconds(
          (tokens['expiresAt'] as num?)?.toInt(),
        ),
        app: Map<String, String>.from(tokens['app'] as Map),
      );
    }

    _log(
      'Exchanging code via backend for provider=$provider '
      'state=${_mask(state)} code=${_mask(code)}',
    );

    final response = await _syncClient.exchangeOAuthCode(
      provider: provider,
      state: state,
      code: code,
    );
    final expiresAt = _expiresAtFromUnixSeconds(response.expiresAt);

    _log(
      'Token exchange succeeded for provider=$provider '
      'hasRefresh=${response.refreshToken?.isNotEmpty == true} '
      'expiresAt=$expiresAt',
    );

    return OAuthTokens(
      accessToken: response.accessToken,
      refreshToken: response.refreshToken,
      expiresAt: expiresAt,
      app: {
        if (response.clientId?.isNotEmpty == true)
          'client_id': response.clientId!,
      },
    );
  }

  // --------------------------------------------------------------------------
  // Step 3a (OneDrive): Fetch drive_id + drive_type from MS Graph
  // --------------------------------------------------------------------------

  Future<({String driveId, String driveType})> fetchOneDriveInfo(
    String accessToken,
  ) async {
    final response = await http
        .get(
          Uri.parse('${RuntimeConfig.oneDriveApiBase}/me/drive'),
          headers: {'Authorization': 'Bearer $accessToken'},
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
            'OneDrive info fetch timed out after 30 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'Failed to fetch OneDrive info (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      throw Exception(
        'Failed to fetch OneDrive info (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return (
      driveId: data['id'] as String,
      driveType: (data['driveType'] as String?) ?? 'personal',
    );
  }

  // --------------------------------------------------------------------------
  // Build the rclone config map to pass to FFI RcloneRegisterRemote
  // --------------------------------------------------------------------------

  /// Returns a key→value map that maps directly to an rclone remote config.
  Map<String, String> buildRcloneConfig({
    required String provider,
    required OAuthTokens tokens,
    String? driveId, // OneDrive
    String? driveType, // OneDrive
  }) {
    final tokenJson = jsonEncode({
      'access_token': tokens.accessToken,
      'token_type': 'Bearer',
      'refresh_token': tokens.refreshToken ?? '',
      'expiry': tokens.expiresAt?.toUtc().toIso8601String() ?? '',
    });

    if (provider == 'google') {
      return {'type': 'drive', ...tokens.app, 'token': tokenJson};
    }

    if (provider == 'onedrive') {
      return {
        'type': 'onedrive',
        ...tokens.app,
        'token': tokenJson,
        if (driveId != null) 'drive_id': driveId,
        if (driveType != null) 'drive_type': driveType,
      };
    }

    if (provider == 'dropbox') {
      return {'type': 'dropbox', ...tokens.app, 'token': tokenJson};
    }

    throw ArgumentError('Unknown OAuth provider: $provider');
  }

  /// The login to store for [tokens]. [existing] holds the kept fields of the
  /// login they replace, if any. OneDrive also needs the drive they open.
  Future<Map<String, String>> loginConfig(
    String provider,
    OAuthTokens tokens, {
    Map<String, String> existing = const {},
  }) async {
    final drive = provider == 'onedrive'
        ? await fetchOneDriveInfo(tokens.accessToken)
        : null;
    return {
      ...existing,
      ...buildRcloneConfig(
        provider: provider,
        tokens: tokens,
        driveId: drive?.driveId,
        driveType: drive?.driveType,
      ),
    };
  }
}

@riverpod
OAuthService oAuthService(Ref ref) => OAuthService(
  ref.watch(syncClientServiceProvider),
  ref.watch(ffiRepositoryProvider),
);
