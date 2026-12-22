import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/config/runtime_config.dart';
import '../../../core/database/app_database.dart';
import '../../../core/ffi/bridge_platform.dart';
import '../../../core/platform/app_runtime.dart';

part 'sync_client_service.g.dart';

@riverpod
SyncClientService syncClientService(Ref ref) {
  return SyncClientService(database: ref.watch(appDatabaseProvider));
}

@riverpod
Future<String> syncServerUrl(Ref ref) {
  return ref.watch(syncClientServiceProvider).getServerUrl();
}

class BackendOAuthStartResponse {
  final String authorizationUrl;
  final String state;
  final String redirectUri;

  const BackendOAuthStartResponse({
    required this.authorizationUrl,
    required this.state,
    required this.redirectUri,
  });

  factory BackendOAuthStartResponse.fromJson(Map<String, dynamic> json) {
    return BackendOAuthStartResponse(
      authorizationUrl: (json['authorizationUrl'] as String?)?.trim() ?? '',
      state: (json['state'] as String?)?.trim() ?? '',
      redirectUri: (json['redirectUri'] as String?)?.trim() ?? '',
    );
  }
}

class BackendOAuthTokenResponse {
  final String accessToken;
  final String? refreshToken;
  final int? expiresAt;
  final String? clientId;

  const BackendOAuthTokenResponse({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.clientId,
  });

  factory BackendOAuthTokenResponse.fromJson(Map<String, dynamic> json) {
    return BackendOAuthTokenResponse(
      accessToken: (json['accessToken'] as String?)?.trim() ?? '',
      refreshToken: (json['refreshToken'] as String?)?.trim(),
      expiresAt: (json['expiresAt'] as num?)?.toInt(),
      clientId: (json['clientId'] as String?)?.trim(),
    );
  }
}

class CustomOAuthAppSummary {
  final String provider;
  final bool configured;
  final String? clientIdMask;
  final bool hasClientSecret;
  final int? updatedAt;

  const CustomOAuthAppSummary({
    required this.provider,
    required this.configured,
    this.clientIdMask,
    required this.hasClientSecret,
    this.updatedAt,
  });

  factory CustomOAuthAppSummary.fromJson(Map<String, dynamic> json) {
    return CustomOAuthAppSummary(
      provider: (json['provider'] as String?)?.trim() ?? '',
      configured: json['configured'] == true,
      clientIdMask: (json['clientIdMask'] as String?)?.trim(),
      hasClientSecret: json['hasClientSecret'] == true,
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
    );
  }
}

/// The sync server address this device talks to. The session itself is held by
/// the engine; this row keeps no token and no account id.
class AuthSessionData {
  const AuthSessionData({required this.serverUrl});

  final String serverUrl;
}

/// Reads and writes the [AuthSessionData] row. The row is only the server
/// address; [AuthSessionStore] hides whether that is the app database or memory.
abstract interface class AuthSessionStore {
  Future<AuthSessionData?> read();

  Future<void> write(AuthSessionData session);
}

class _DatabaseAuthSessionStore implements AuthSessionStore {
  _DatabaseAuthSessionStore(this._database);

  static const _sessionId = 1;

  final AppDatabase _database;

  @override
  Future<AuthSessionData?> read() async {
    final row = await (_database.select(
      _database.syncSessions,
    )..where((table) => table.id.equals(_sessionId))).getSingleOrNull();
    if (row == null) return null;
    return AuthSessionData(serverUrl: row.serverUrl);
  }

  @override
  Future<void> write(AuthSessionData session) {
    return _database
        .into(_database.syncSessions)
        .insertOnConflictUpdate(
          SyncSessionsCompanion(
            id: const Value(_sessionId),
            serverUrl: Value(session.serverUrl),
            // Clears tokens and ids that builds before the engine sign-in stored.
            token: const Value(null),
            userId: const Value(null),
            email: const Value(null),
            expiresAt: const Value(null),
          ),
        );
  }
}

/// A request the server refused, or a session the engine could not renew.
/// [code] is the machine-readable reason when there is one.
class SyncServerException implements Exception {
  const SyncServerException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// The account's access token from the engine, read for one request. Null when
/// signed out. Throws a [SyncServerException] when there is a session that
/// could not be renewed: without its token a request would silently become one
/// of nobody.
typedef AccessTokenSource = Future<String?> Function();

/// The address of the server the account is signed in to. Null when signed out.
typedef AccountServerSource = Future<String?> Function();

Future<String?> _engineServerUrl() async {
  final result = await FFIBridge.accountCall('AccountStatus', const {});
  final data = result['data'];
  if (result['success'] != true || data is! Map) {
    throw StateError('The account status could not be read.');
  }
  final url = data['signedIn'] == true ? data['serverUrl'] : null;
  return url is String && url.isNotEmpty ? url : null;
}

/// A typed server address, ready to store: with `https://` when no scheme was
/// typed and without a slash at the end. Null when it is not an address. Plain
/// `http://` passes here; the engine takes it only for this computer or a
/// private network.
String? parseServerAddress(String typed) {
  final text = typed.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null ||
      !(uri.isScheme('https') || uri.isScheme('http')) ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri.toString().replaceFirst(RegExp(r'/+$'), '');
}

Future<String?> _engineAccessToken() async => accessTokenFrom(
  await FFIBridge.accountCall('AccountAccessToken', const {}),
);

/// The token in the engine's answer; see [AccessTokenSource].
@visibleForTesting
String? accessTokenFrom(Map<String, dynamic> result) {
  if (result['success'] != true) {
    final code = result['code'] as String?;
    if (code == 'NOT_SIGNED_IN') return null;
    throw SyncServerException(
      (result['error'] as String?) ?? 'The account request failed.',
      code: code,
    );
  }
  final data = result['data'];
  final token = data is Map ? data['accessToken'] : null;
  return token is String && token.isNotEmpty ? token : null;
}

class SyncClientService {
  static const _defaultServerUrl = RuntimeConfig.syncServerUrl;

  final http.Client _http;
  final AuthSessionStore _sessionStore;

  /// The server the last request went to. Settled per request.
  String serverUrl;
  String _savedServerUrl;

  /// False when the engine could not name the account's server. No access token
  /// is sent then.
  bool _accountServerKnown = false;

  final AccessTokenSource _accessTokenSource;
  final AccountServerSource _accountServerSource;
  Future<void>? _initializationFuture;

  SyncClientService({
    required AppDatabase database,
    String? serverUrl,
    http.Client? httpClient,
    AuthSessionStore? sessionStore,
    AccessTokenSource? accessTokenSource,
    AccountServerSource? accountServerSource,
  }) : _http = httpClient ?? http.Client(),
       _sessionStore = sessionStore ?? _DatabaseAuthSessionStore(database),
       _accessTokenSource = accessTokenSource ?? _engineAccessToken,
       _accountServerSource = accountServerSource ?? _engineServerUrl,
       serverUrl = serverUrl ?? _resolveDefaultServerUrl(),
       _savedServerUrl = serverUrl ?? _resolveDefaultServerUrl();

  /// The embedded web build is served by the sync server itself, so it talks
  /// to the same origin (e.g. https://api.syncter.com) rather than the
  /// compile-time localhost default. Non-embedded variants keep the dart-define
  /// (or its `http://localhost:8080` default).
  static String get defaultServerAddress => _resolveDefaultServerUrl();

  static String _resolveDefaultServerUrl() {
    if (kIsWeb && AppRuntime.isEmbeddedWeb) {
      final origin = Uri.base.origin;
      if (origin.isNotEmpty && origin != 'null') {
        return origin;
      }
    }
    return _defaultServerUrl;
  }

  /// The server in use: the one the account is signed in to, else the address
  /// saved on this device.
  Future<String> getServerUrl() async {
    await _ensureInitialized();
    return serverUrl;
  }

  /// Saves the address the next sign-in uses.
  Future<void> setServerUrl(String url) async {
    await _ensureInitialized();
    await _upsertSession(serverUrl: url);
    _savedServerUrl = url;
  }

  // ============================================================================
  // AUTHENTICATION
  // ============================================================================

  Future<BackendOAuthStartResponse> startOAuth({
    required String provider,
    required String redirectUri,
    bool useCustomProviderCredentials = false,
    String? clientIdHint,
  }) async {
    final response = await _postPublic('/api/v1/oauth/start', {
      'provider': provider,
      'redirectUri': redirectUri,
      'useCustomProviderCredentials': useCustomProviderCredentials,
      if (clientIdHint != null && clientIdHint.trim().isNotEmpty)
        'clientIdHint': clientIdHint.trim(),
    });
    return BackendOAuthStartResponse.fromJson(response);
  }

  Future<BackendOAuthTokenResponse> exchangeOAuthCode({
    required String provider,
    required String state,
    required String code,
  }) async {
    final response = await _postPublic('/api/v1/oauth/exchange', {
      'provider': provider,
      'state': state,
      'code': code,
    });
    return BackendOAuthTokenResponse.fromJson(response);
  }

  Future<CustomOAuthAppSummary> getCustomOAuthAppSummary(
    String provider,
  ) async {
    final response = await _getAuthorized(
      '/api/v1/oauth/providers/${provider.trim()}/custom-app',
    );
    return CustomOAuthAppSummary.fromJson(response);
  }

  Future<CustomOAuthAppSummary> saveCustomOAuthApp({
    required String provider,
    required String clientId,
    String? clientSecret,
  }) async {
    final response = await _requestAuthorized(
      method: 'PUT',
      path: '/api/v1/oauth/providers/${provider.trim()}/custom-app',
      body: {
        'clientId': clientId.trim(),
        'clientSecret': clientSecret?.trim() ?? '',
      },
    );
    return CustomOAuthAppSummary.fromJson(response);
  }

  Future<void> deleteCustomOAuthApp(String provider) async {
    await _requestAuthorized(
      method: 'DELETE',
      path: '/api/v1/oauth/providers/${provider.trim()}/custom-app',
    );
  }

  Future<Map<String, dynamic>> invokeEmbeddedLocalRepositoryOperation(
    String operation, {
    Map<String, dynamic>? payload,
  }) async {
    await _ensureInitialized();

    if (!(kIsWeb && AppRuntime.isEmbeddedWeb)) {
      return {
        'success': false,
        'error': 'Embedded local repository operations are only available from the embedded web build.',
        'code': 'EMBEDDED_ONLY',
      };
    }

    try {
      final request = http.Request(
        'POST',
        Uri.parse(_embeddedLocalRepositoryUrl(operation)),
      );
      request.headers['Content-Type'] = 'application/json';
      final token = await _accessTokenSource();
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (payload != null) {
        request.body = jsonEncode(payload);
      }

      final streamed = await _http.send(request);
      final response = await http.Response.fromStream(streamed);
      final normalizedBody = response.body.trim();
      if (normalizedBody.isEmpty) {
        return {
          'success': response.statusCode >= 200 && response.statusCode < 300,
          'data': const <String, dynamic>{},
        };
      }

      final decoded = jsonDecode(normalizedBody);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }

      return {
        'success': false,
        'error': 'Unexpected embedded local repository response',
        'code': 'INVALID_RESPONSE',
      };
    } catch (error) {
      return {
        'success': false,
        'error': 'Embedded local repository request failed: $error',
        'code': 'REQUEST_FAILED',
      };
    }
  }

  // ============================================================================
  // SESSION
  // ============================================================================

  /// The account's access token for one request, or null when signed out. The
  /// engine holds the session; nothing here keeps the token.
  Future<String?> getAuthToken() async {
    await _ensureInitialized();
    return _accountServerKnown ? _accessTokenSource() : null;
  }

  /// Settles the address for one request. The account's own server wins, so its
  /// access token never goes to another address.
  Future<void> _ensureInitialized() async {
    await (_initializationFuture ??= _initialize());
    try {
      serverUrl = await _accountServerSource() ?? _savedServerUrl;
      _accountServerKnown = true;
    } on Object catch (error) {
      debugPrint('[SyncClientService] no account server: ${error.runtimeType}');
      serverUrl = _savedServerUrl;
      _accountServerKnown = false;
    }
  }

  Future<void> _initialize() async {
    final session = await _sessionStore.read();
    if (session == null) {
      final url = _resolveDefaultServerUrl();
      await _sessionStore.write(AuthSessionData(serverUrl: url));
      _savedServerUrl = url;
      return;
    }

    _savedServerUrl = session.serverUrl.trim().isEmpty
        ? _resolveDefaultServerUrl()
        : session.serverUrl;
  }

  String _embeddedLocalRepositoryUrl(String operation) {
    final encodedOperation = Uri.encodeComponent(operation.trim());
    return Uri.base
        .resolve('/api/v1/embedded/local-repository/$encodedOperation')
        .toString();
  }

  /// Headers with the account's access token, read from the engine for this
  /// request. Throws when signed out.
  Future<Map<String, String>> _authorizedHeaders({
    String? contentType = 'application/json',
  }) async {
    final token = _accountServerKnown ? await _accessTokenSource() : null;
    if (token == null) {
      throw Exception('You must log in before using the sync backend');
    }

    return {
      if (contentType != null) 'Content-Type': contentType,
      'Authorization': 'Bearer $token',
    };
  }

  Future<Map<String, dynamic>> _getAuthorized(String path) async {
    await _ensureInitialized();
    final response = await _http.get(
      Uri.parse('$serverUrl$path'),
      headers: await _authorizedHeaders(contentType: null),
    );
    return _decodeResponse(response);
  }

  /// Works without an account. A signed-in account is named, so the server can
  /// use the person's own OAuth app.
  Future<Map<String, dynamic>> _postPublic(
    String path,
    Map<String, dynamic> body,
  ) async {
    final token = await getAuthToken();
    final response = await _http.post(
      Uri.parse('$serverUrl$path'),
      headers: {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode == 204) return const <String, dynamic>{};
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _requestAuthorized({
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) async {
    await _ensureInitialized();

    final request = http.Request(method, Uri.parse('$serverUrl$path'));
    request.headers.addAll(await _authorizedHeaders());
    if (body != null) {
      request.body = jsonEncode(body);
    }

    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 204) {
      return const <String, dynamic>{};
    }

    return _decodeResponse(response);
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    final normalizedBody = response.body.trim();
    final payload = normalizedBody.isEmpty
        ? const <String, dynamic>{}
        : (jsonDecode(normalizedBody) as Map<String, dynamic>);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return payload;
    }

    final message = (payload['error'] as String?)?.trim();
    throw SyncServerException(
      message?.isNotEmpty == true ? message! : response.body,
      code: payload['code'] as String?,
    );
  }

  Future<void> _upsertSession({String? serverUrl}) async {
    final current = await _sessionStore.read();
    final nextServerUrl = (serverUrl ?? current?.serverUrl ?? this.serverUrl)
        .trim();
    await _sessionStore.write(
      AuthSessionData(
        serverUrl: nextServerUrl.isEmpty
            ? _resolveDefaultServerUrl()
            : nextServerUrl,
      ),
    );
  }
}
