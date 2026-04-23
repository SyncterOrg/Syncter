import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/oauth/oauth_constants.dart';
import '../application/oauth_controller.dart' show CloudFolder;

part 'oauth_service.g.dart';

// ============================================================================
// PKCE
// ============================================================================

class PkceChallenge {
  final String verifier;
  final String challenge;

  const PkceChallenge({required this.verifier, required this.challenge});

  /// Generates a fresh PKCE pair using S256.
  ///
  /// - verifier  : BASE64URL(32 random bytes), padding stripped
  /// - challenge : BASE64URL(SHA-256(ASCII(verifier))), padding stripped
  factory PkceChallenge.generate() {
    final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    final verifier = base64Url.encode(bytes).replaceAll('=', '');
    final digest = sha256.convert(utf8.encode(verifier));
    final challenge = base64Url.encode(digest.bytes).replaceAll('=', '');
    return PkceChallenge(verifier: verifier, challenge: challenge);
  }
}

// ============================================================================
// TOKEN RESPONSE
// ============================================================================

class OAuthTokens {
  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;

  const OAuthTokens({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
  });
}

class OAuthRefreshException implements Exception {
  final String message;
  final bool userInteractionRequired;

  const OAuthRefreshException(
    this.message, {
    this.userInteractionRequired = false,
  });

  @override
  String toString() => message;
}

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
  // No sync-server dependency — all network calls go to provider endpoints.
  static const Duration silentRefreshThreshold = Duration(minutes: 5);

  void _log(String message) {
    debugPrint('[OAuthService] $message');
  }

  String _mask(String value, {int visible = 8}) {
    if (value.isEmpty) return '<empty>';
    if (value.length <= visible) return value;
    return '${value.substring(0, visible)}...';
  }

  int? _parseExpiresInSeconds(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  DateTime? _expiresAtFromResponse(Map<String, dynamic> data) {
    final expiresIn = _parseExpiresInSeconds(data['expires_in']);
    if (expiresIn == null || expiresIn <= 0) {
      return null;
    }
    return DateTime.now().toUtc().add(Duration(seconds: expiresIn));
  }

  Map<String, dynamic>? _decodeRcloneToken(Map<String, String> config) {
    final raw = config['token']?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return decoded;
  }

  DateTime? _parseTokenExpiry(Map<String, dynamic>? tokenData) {
    final raw = tokenData?['expiry'];
    if (raw is! String || raw.trim().isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw.trim())?.toUtc();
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

  bool canSilentlyRefreshRcloneConfig(Map<String, String> config) {
    final provider = providerForRcloneConfig(config);
    if (provider == null) {
      return false;
    }

    final refreshToken =
        (_decodeRcloneToken(config)?['refresh_token'] as String?)?.trim();
    return refreshToken != null && refreshToken.isNotEmpty;
  }

  bool shouldRefreshRcloneConfig(
    Map<String, String> config, {
    Duration threshold = silentRefreshThreshold,
  }) {
    if (!canSilentlyRefreshRcloneConfig(config)) {
      return false;
    }

    final expiry = _parseTokenExpiry(_decodeRcloneToken(config));
    if (expiry == null) {
      return false;
    }

    return !expiry.isAfter(DateTime.now().toUtc().add(threshold));
  }

  bool shouldRefreshTokens(
    OAuthTokens tokens, {
    Duration threshold = silentRefreshThreshold,
  }) {
    final expiry = tokens.expiresAt?.toUtc();
    if (expiry == null) {
      return false;
    }
    return !expiry.isAfter(DateTime.now().toUtc().add(threshold));
  }

  OAuthTokens? tokensFromRcloneConfig(Map<String, String> config) {
    final tokenData = _decodeRcloneToken(config);
    final accessToken = (tokenData?['access_token'] as String?)?.trim();
    if (accessToken == null || accessToken.isEmpty) {
      return null;
    }
    final refreshToken = (tokenData?['refresh_token'] as String?)?.trim();
    return OAuthTokens(
      accessToken: accessToken,
      refreshToken: refreshToken?.isNotEmpty == true ? refreshToken : null,
      expiresAt: _parseTokenExpiry(tokenData),
    );
  }

  Map<String, String> withTokensOnRcloneConfig(
    Map<String, String> config,
    OAuthTokens tokens,
  ) {
    final tokenData = _decodeRcloneToken(config) ?? <String, dynamic>{};
    final currentRefreshToken = (tokenData['refresh_token'] as String?)?.trim();
    final updatedToken = <String, dynamic>{
      ...tokenData,
      'access_token': tokens.accessToken,
      'token_type':
          (tokenData['token_type'] as String?)?.trim().isNotEmpty == true
          ? (tokenData['token_type'] as String).trim()
          : 'Bearer',
      'refresh_token': tokens.refreshToken ?? currentRefreshToken ?? '',
      'expiry': tokens.expiresAt?.toUtc().toIso8601String() ?? '',
    };

    return {
      ...config,
      'token': jsonEncode(updatedToken),
    };
  }

  String redirectUriForProvider(
    String provider, {
    int? loopbackPort,
    String? redirectUriOverride,
  }) {
    if (redirectUriOverride != null && redirectUriOverride.trim().isNotEmpty) {
      _log('Resolved redirect URI for $provider from override: $redirectUriOverride');
      return redirectUriOverride;
    }

    if (provider == 'google' || provider == 'dropbox') {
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

  /// Returns the URL to open in the system browser plus the PKCE verifier and
  /// random state token that must be held in memory until Step 2.
  ({String url, String state, String pkceVerifier, String redirectUri})
  buildAuthUrl(
    String provider, {
    int? loopbackPort,
    String? redirectUriOverride,
  }) {
    final pkce = PkceChallenge.generate();
    final stateBytes = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    );
    final state = base64Url.encode(stateBytes).replaceAll('=', '');
    final redirectUri = redirectUriForProvider(
      provider,
      loopbackPort: loopbackPort,
      redirectUriOverride: redirectUriOverride,
    );

    _log(
      'Building auth URL for provider=$provider '
      'redirectUri=$redirectUri state=${_mask(state)}',
    );

    late String authEndpoint;
    late String clientId;
    late String scopes;
    final extraParams = <String, String>{};

    if (provider == 'google') {
      authEndpoint = OAuthConstants.googleAuthEndpoint;
      clientId = OAuthConstants.googleClientId;
      scopes = OAuthConstants.googleScopes;
      extraParams['access_type'] = 'offline';
      extraParams['prompt'] = 'consent';
    } else if (provider == 'onedrive') {
      authEndpoint = OAuthConstants.oneDriveAuthEndpoint;
      clientId = OAuthConstants.oneDriveClientId;
      scopes = OAuthConstants.oneDriveScopes;
    } else if (provider == 'dropbox') {
      authEndpoint = OAuthConstants.dropboxAuthEndpoint;
      clientId = OAuthConstants.dropboxClientId;
      scopes = OAuthConstants.dropboxScopes;
      extraParams['token_access_type'] = 'offline';
      extraParams['include_granted_scopes'] = 'user';
    } else {
      throw ArgumentError(
        'Unknown OAuth provider (Cloudflare R2 uses the API-token flow): $provider',
      );
    }

    if (provider == 'dropbox' &&
        (clientId.isEmpty || clientId.startsWith('YOUR_'))) {
      throw ArgumentError(
        'Dropbox OAuth is not configured. Set DROPBOX_CLIENT_ID in frontend/.env.',
      );
    }

    final params = <String, String>{
      'client_id': clientId,
      'response_type': 'code',
      'redirect_uri': redirectUri,
      'scope': scopes,
      'state': state,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      ...extraParams,
    };

    final url = Uri.parse(
      authEndpoint,
    ).replace(queryParameters: params).toString();
    _log('Built auth URL for provider=$provider endpoint=$authEndpoint');
    return (
      url: url,
      state: state,
      pkceVerifier: pkce.verifier,
      redirectUri: redirectUri,
    );
  }

  // --------------------------------------------------------------------------
  // Step 2: Exchange authorization code → tokens
  // --------------------------------------------------------------------------

  /// Direct HTTPS POST to the provider's token endpoint.
  /// No sync server is involved.
  Future<OAuthTokens> exchangeCode({
    required String provider,
    required String code,
    required String pkceVerifier,
    required String redirectUri,
  }) async {
    late String tokenEndpoint;
    late String clientId;
    String? clientSecret;

    if (provider == 'google') {
      tokenEndpoint = OAuthConstants.googleTokenEndpoint;
      clientId = OAuthConstants.googleClientId;
      clientSecret = OAuthConstants.googleClientSecret;
    } else if (provider == 'onedrive') {
      tokenEndpoint = OAuthConstants.oneDriveTokenEndpoint;
      clientId = OAuthConstants.oneDriveClientId;
    } else if (provider == 'dropbox') {
      tokenEndpoint = OAuthConstants.dropboxTokenEndpoint;
      clientId = OAuthConstants.dropboxClientId;
      clientSecret = OAuthConstants.dropboxClientSecret.isEmpty
          ? null
          : OAuthConstants.dropboxClientSecret;
    } else {
      throw ArgumentError(
        'Unknown OAuth provider (Cloudflare R2 uses the API-token flow): $provider',
      );
    }

    _log(
      'Exchanging code for provider=$provider '
      'redirectUri=$redirectUri code=${_mask(code)} '
      'verifier=${_mask(pkceVerifier)} clientId=${_mask(clientId)} '
      'hasClientSecret=${clientSecret?.isNotEmpty == true}',
    );

    final response = await http
        .post(
          Uri.parse(tokenEndpoint),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {
            'client_id': clientId,
            if (clientSecret != null && clientSecret.isNotEmpty)
              'client_secret': clientSecret,
            'grant_type': 'authorization_code',
            'code': code,
            'redirect_uri': redirectUri,
            'code_verifier': pkceVerifier,
          },
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
            'Token exchange timed out after 30 seconds',
          ),
        );

    _log(
      'Token endpoint response for provider=$provider '
      'status=${response.statusCode} body=${response.body}',
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Token exchange failed (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final expiresAt = _expiresAtFromResponse(data);

    _log(
      'Token exchange succeeded for provider=$provider '
      'hasRefresh=${(data['refresh_token'] as String?)?.isNotEmpty == true} '
      'expiresAt=$expiresAt',
    );

    return OAuthTokens(
      accessToken: data['access_token'] as String,
      refreshToken: data['refresh_token'] as String?,
      expiresAt: expiresAt,
    );
  }

  Future<OAuthTokens> refreshTokens({
    required String provider,
    required String refreshToken,
  }) async {
    late String tokenEndpoint;
    late String clientId;
    String? clientSecret;

    if (provider == 'google') {
      tokenEndpoint = OAuthConstants.googleTokenEndpoint;
      clientId = OAuthConstants.googleClientId;
      clientSecret = OAuthConstants.googleClientSecret;
    } else if (provider == 'onedrive') {
      tokenEndpoint = OAuthConstants.oneDriveTokenEndpoint;
      clientId = OAuthConstants.oneDriveClientId;
    } else if (provider == 'dropbox') {
      tokenEndpoint = OAuthConstants.dropboxTokenEndpoint;
      clientId = OAuthConstants.dropboxClientId;
      clientSecret = OAuthConstants.dropboxClientSecret.isEmpty
          ? null
          : OAuthConstants.dropboxClientSecret;
    } else {
      throw ArgumentError('Silent refresh is not supported for: $provider');
    }

    _log(
      'Refreshing token for provider=$provider '
      'refresh=${_mask(refreshToken)} clientId=${_mask(clientId)}',
    );

    final response = await http
        .post(
          Uri.parse(tokenEndpoint),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {
            'client_id': clientId,
            if (clientSecret != null && clientSecret.isNotEmpty)
              'client_secret': clientSecret,
            'grant_type': 'refresh_token',
            'refresh_token': refreshToken,
          },
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
            'Token refresh timed out after 30 seconds',
          ),
        );

    _log(
      'Refresh response for provider=$provider '
      'status=${response.statusCode} body=${response.body}',
    );

    if (response.statusCode != 200) {
      final normalizedBody = response.body.toLowerCase();
      throw OAuthRefreshException(
        'Token refresh failed (${response.statusCode}): ${response.body}',
        userInteractionRequired:
            normalizedBody.contains('invalid_grant') ||
            normalizedBody.contains('interaction_required') ||
            normalizedBody.contains('invalid_client') ||
            normalizedBody.contains('unauthorized_client'),
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final expiresAt = _expiresAtFromResponse(data);
    final nextRefreshToken = (data['refresh_token'] as String?)?.trim();

    return OAuthTokens(
      accessToken: data['access_token'] as String,
      refreshToken: nextRefreshToken?.isNotEmpty == true
          ? nextRefreshToken
          : refreshToken,
      expiresAt: expiresAt,
    );
  }

  Future<Map<String, String>> refreshRcloneConfig(
    Map<String, String> config,
  ) async {
    final provider = providerForRcloneConfig(config);
    if (provider == null) {
      throw const OAuthRefreshException(
        'Silent refresh is not supported for this remote',
      );
    }

    final tokenData = _decodeRcloneToken(config);
    final refreshToken = (tokenData?['refresh_token'] as String?)?.trim();
    if (refreshToken == null || refreshToken.isEmpty) {
      throw const OAuthRefreshException(
        'No refresh token is available for this remote',
        userInteractionRequired: true,
      );
    }

    final refreshed = await refreshTokens(
      provider: provider,
      refreshToken: refreshToken,
    );

      return withTokensOnRcloneConfig(config, refreshed);
  }

  // --------------------------------------------------------------------------
  // Step 3a (OneDrive): Fetch drive_id + drive_type from MS Graph
  // --------------------------------------------------------------------------

  Future<({String driveId, String driveType})> fetchOneDriveInfo(
    String accessToken,
  ) async {
    final response = await http
        .get(
          Uri.parse('https://graph.microsoft.com/v1.0/me/drive'),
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
  // Step 3b (Cloudflare R2 guided): List R2 buckets via API token
  // --------------------------------------------------------------------------

  /// Returns a flat list of (accountId, bucketName) tuples across all accounts
  /// the API token can access.
  Future<List<({String accountId, String bucketName})>> listR2Buckets(
    String apiToken,
  ) async {
    final accountsResp = await http
        .get(
          Uri.parse('https://api.cloudflare.com/client/v4/accounts'),
          headers: {'Authorization': 'Bearer $apiToken'},
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
            'Cloudflare accounts list timed out after 30 seconds',
          ),
        );

    if (accountsResp.statusCode != 200) {
      throw Exception(
        'Failed to list CF accounts (${accountsResp.statusCode}): '
        '${accountsResp.body}',
      );
    }

    final accountsData = jsonDecode(accountsResp.body) as Map<String, dynamic>;
    final accounts = (accountsData['result'] as List<dynamic>?) ?? const [];

    if (accounts.isEmpty) {
      throw Exception('No Cloudflare accounts accessible with this token');
    }

    final results = <({String accountId, String bucketName})>[];

    for (final account in accounts) {
      final accountId = account['id'] as String;
      final bucketsResp = await http
          .get(
            Uri.parse(
              'https://api.cloudflare.com/client/v4/accounts/$accountId/r2/buckets',
            ),
            headers: {'Authorization': 'Bearer $apiToken'},
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () => throw TimeoutException(
              'R2 buckets list timed out after 30 seconds',
            ),
          );

      if (bucketsResp.statusCode == 200) {
        final bucketsData =
            jsonDecode(bucketsResp.body) as Map<String, dynamic>;
        final buckets =
            (bucketsData['result']?['buckets'] as List<dynamic>?) ?? const [];
        for (final bucket in buckets) {
          results.add((
            accountId: accountId,
            bucketName: bucket['name'] as String,
          ));
        }
      }
    }

    return results;
  }

  // --------------------------------------------------------------------------
  // Step 3c (Cloudflare R2): Create temporary S3 credentials for a bucket
  //
  // Uses POST /accounts/:account_id/storage/r2/temporary_credentials which
  // returns { access_key_id, secret_access_key, session_token, expiration }.
  // These credentials are valid for [durationSeconds] seconds (default 1 day).
  // --------------------------------------------------------------------------

  Future<({String accessKeyId, String secretAccessKey, String? sessionToken})>
  createR2Credentials({
    required String apiToken,
    required String accountId,
    required String bucketName,
    int durationSeconds = 86400,
  }) async {
    final response = await http
        .post(
          Uri.parse(
            '${OAuthConstants.cloudflareApiBase}/accounts/$accountId/storage/r2/temporary_credentials',
          ),
          headers: {
            'Authorization': 'Bearer $apiToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'name': 'restic-client-$bucketName',
            'duration': durationSeconds,
            'permissions': ['READ', 'WRITE'],
            'buckets': [bucketName],
          }),
        )
        .timeout(
          const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
            'R2 credential creation timed out after 30 seconds',
          ),
        );

    if (response.statusCode != 200) {
      throw Exception(
        'Failed to create R2 credentials (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    // The API returns the fields at the top level (not nested under 'result')
    // when using the temporary_credentials endpoint.
    final result = (data['result'] as Map<String, dynamic>?) ?? data;
    return (
      accessKeyId: result['access_key_id'] as String,
      secretAccessKey: result['secret_access_key'] as String,
      sessionToken: result['session_token'] as String?,
    );
  }

  // --------------------------------------------------------------------------
  // Step 3d (Google Drive): list top-level folders for the folder picker
  // --------------------------------------------------------------------------

  /// Returns the top-level folders visible to the app in the user's Drive.
  /// Requires the `drive` or `drive.readonly` scope.
  Future<List<CloudFolder>> listGoogleDriveFolders(String accessToken) async {
    // Query for folders in the root
    const query =
        "mimeType='application/vnd.google-apps.folder' and 'root' in parents and trashed=false";
    final uri = Uri.parse('https://www.googleapis.com/drive/v3/files').replace(
      queryParameters: {
        'q': query,
        'fields': 'files(id,name)',
        'pageSize': '50',
        'orderBy': 'name',
      },
    );
    final response = await http
        .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'Google Drive folder list timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'Google Drive rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      // Non-fatal — return empty list; user can still choose root
      _log(
        'listGoogleDriveFolders returned ${response.statusCode}: ${response.body}',
      );
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final files = (data['files'] as List<dynamic>?) ?? [];
    return files
        .map(
          (f) => CloudFolder(id: f['id'] as String, name: f['name'] as String),
        )
        .toList();
  }

  // --------------------------------------------------------------------------
  // Step 3e (OneDrive): list top-level folders for the folder picker
  // --------------------------------------------------------------------------

  /// Returns the top-level folders in the user's OneDrive root.
  /// Requires the `Files.ReadWrite` scope (already requested).
  Future<List<CloudFolder>> listOneDriveFolders(String accessToken) async {
    final uri = Uri.parse(
      'https://graph.microsoft.com/v1.0/me/drive/root/children'
      '?\$filter=folder ne null&\$select=id,name&\$top=50&\$orderby=name',
    );
    final response = await http
        .get(uri, headers: {'Authorization': 'Bearer $accessToken'})
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'OneDrive folder list timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'OneDrive rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      _log(
        'listOneDriveFolders returned ${response.statusCode}: ${response.body}',
      );
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (data['value'] as List<dynamic>?) ?? [];
    return items
        .map(
          (f) => CloudFolder(id: f['id'] as String, name: f['name'] as String),
        )
        .toList();
  }

  String _joinDropboxPath(String? parentPath, String childName) {
    final trimmedChild = childName.trim();
    final trimmedParent = parentPath?.trim() ?? '';
    if (trimmedParent.isEmpty || trimmedParent == '/') {
      return '/$trimmedChild';
    }

    final withLeadingSlash = trimmedParent.startsWith('/')
        ? trimmedParent
        : '/$trimmedParent';
    final normalizedParent = withLeadingSlash.endsWith('/')
        ? withLeadingSlash.substring(0, withLeadingSlash.length - 1)
        : withLeadingSlash;
    return '$normalizedParent/$trimmedChild';
  }

  Future<List<CloudFolder>> listDropboxFolders(String accessToken) async {
    final response = await http
        .post(
          Uri.parse('https://api.dropboxapi.com/2/files/list_folder'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'path': '',
            'recursive': false,
            'include_deleted': false,
            'include_has_explicit_shared_members': false,
            'include_mounted_folders': true,
            'include_non_downloadable_files': true,
          }),
        )
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'Dropbox folder list timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'Dropbox rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      _log(
        'listDropboxFolders returned ${response.statusCode}: ${response.body}',
      );
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final entries = (data['entries'] as List<dynamic>?) ?? const [];
    final folders = entries
        .where((entry) => (entry as Map<String, dynamic>)['.tag'] == 'folder')
        .map((entry) {
          final folder = entry as Map<String, dynamic>;
          final name = (folder['name'] as String?)?.trim() ?? 'Untitled';
          final path = (folder['path_display'] as String?)?.trim();
          return CloudFolder(
            id: path?.isNotEmpty == true ? path! : '/$name',
            name: name,
          );
        })
        .toList()
      ..sort(
        (left, right) =>
            left.name.toLowerCase().compareTo(right.name.toLowerCase()),
      );
    return folders;
  }

  Future<CloudFolder> createGoogleDriveFolder(
    String accessToken,
    String name, {
    String? parentId,
  }) async {
    final response = await http
        .post(
          Uri.parse('https://www.googleapis.com/drive/v3/files'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'name': name,
            'mimeType': 'application/vnd.google-apps.folder',
            if (parentId != null && parentId.trim().isNotEmpty)
              'parents': [parentId],
          }),
        )
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'Google Drive folder creation timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'Google Drive rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      throw Exception(
        'Failed to create Google Drive folder (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return CloudFolder(
      id: data['id'] as String,
      name: (data['name'] as String?) ?? name,
    );
  }

  Future<CloudFolder> createOneDriveFolder(
    String accessToken,
    String name, {
    String? parentId,
  }) async {
    final endpoint = parentId != null && parentId.trim().isNotEmpty
        ? 'https://graph.microsoft.com/v1.0/me/drive/items/$parentId/children'
        : 'https://graph.microsoft.com/v1.0/me/drive/root/children';
    final response = await http
        .post(
          Uri.parse(endpoint),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'name': name,
            'folder': <String, dynamic>{},
            '@microsoft.graph.conflictBehavior': 'rename',
          }),
        )
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'OneDrive folder creation timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 201 && response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'OneDrive rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      throw Exception(
        'Failed to create OneDrive folder (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return CloudFolder(
      id: data['id'] as String,
      name: (data['name'] as String?) ?? name,
    );
  }

  Future<CloudFolder> createDropboxFolder(
    String accessToken,
    String name, {
    String? parentPath,
  }) async {
    final targetPath = _joinDropboxPath(parentPath, name);
    final response = await http
        .post(
          Uri.parse('https://api.dropboxapi.com/2/files/create_folder_v2'),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'path': targetPath,
            'autorename': false,
          }),
        )
        .timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException(
            'Dropbox folder creation timed out after 20 seconds',
          ),
        );

    if (response.statusCode != 200) {
      if (_isUnauthorizedStatus(response.statusCode)) {
        throw OAuthApiException(
          'Dropbox rejected the access token (${response.statusCode}): ${response.body}',
          authRejected: true,
        );
      }
      throw Exception(
        'Failed to create Dropbox folder (${response.statusCode}): ${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final metadata = (data['metadata'] as Map<String, dynamic>?) ?? const {};
    final pathDisplay = (metadata['path_display'] as String?)?.trim();
    return CloudFolder(
      id: pathDisplay?.isNotEmpty == true ? pathDisplay! : targetPath,
      name: (metadata['name'] as String?)?.trim().isNotEmpty == true
          ? metadata['name'] as String
          : name,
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
    String? r2AccessKey, // R2
    String? r2SecretKey, // R2
    String? r2AccountId, // R2
    String? r2SessionToken, // R2 (temporary credentials only)
  }) {
    final tokenJson = jsonEncode({
      'access_token': tokens.accessToken,
      'token_type': 'Bearer',
      'refresh_token': tokens.refreshToken ?? '',
      'expiry': tokens.expiresAt?.toUtc().toIso8601String() ?? '',
    });

    if (provider == 'google') {
      return {
        'type': 'drive',
        'client_id': OAuthConstants.googleClientId,
        'client_secret': OAuthConstants.googleClientSecret,
        'scope': 'drive',
        'token': tokenJson,
      };
    }

    if (provider == 'onedrive') {
      return {
        'type': 'onedrive',
        'client_id': OAuthConstants.oneDriveClientId,
        'token': tokenJson,
        if (driveId != null) 'drive_id': driveId,
        if (driveType != null) 'drive_type': driveType,
      };
    }

    if (provider == 'dropbox') {
      return {
        'type': 'dropbox',
        'client_id': OAuthConstants.dropboxClientId,
        if (OAuthConstants.dropboxClientSecret.isNotEmpty)
          'client_secret': OAuthConstants.dropboxClientSecret,
        'token': tokenJson,
      };
    }

    if (provider == 'cloudflare') {
      return {
        'type': 's3',
        'provider': 'Cloudflare',
        'access_key_id': r2AccessKey ?? '',
        'secret_access_key': r2SecretKey ?? '',
        'endpoint': 'https://$r2AccountId.r2.cloudflarestorage.com',
        if (r2SessionToken != null && r2SessionToken.isNotEmpty)
          'session_token': r2SessionToken,
      };
    }

    throw ArgumentError('Unknown OAuth provider: $provider');
  }
}

@riverpod
OAuthService oAuthService(Ref ref) => OAuthService();
