import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/config/runtime_config.dart';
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

class AuthResponse {
  final String token;
  final String userId;
  final String email;
  final int expiresAt;

  AuthResponse({
    required this.token,
    required this.userId,
    required this.email,
    required this.expiresAt,
  });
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

class SyncDocumentSnapshot {
  final String kind;
  final bool exists;
  final Map<String, dynamic>? payload;
  final int version;
  final int? updatedAt;
  final String? lastWriterDeviceId;

  const SyncDocumentSnapshot({
    required this.kind,
    required this.exists,
    this.payload,
    required this.version,
    this.updatedAt,
    this.lastWriterDeviceId,
  });

  factory SyncDocumentSnapshot.fromJson(Map<String, dynamic> json) {
    final rawPayload = json['payload'];
    return SyncDocumentSnapshot(
      kind: (json['kind'] as String?)?.trim() ?? '',
      exists: json['exists'] != false,
      payload: rawPayload is Map<String, dynamic>
          ? Map<String, dynamic>.from(rawPayload)
          : rawPayload is Map
          ? Map<String, dynamic>.from(rawPayload)
          : null,
      version: (json['version'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
      lastWriterDeviceId: (json['lastWriterDeviceId'] as String?)?.trim(),
    );
  }
}

class SyncDocumentConflictException implements Exception {
  final String kind;
  final SyncDocumentSnapshot remoteDocument;
  final String message;

  const SyncDocumentConflictException({
    required this.kind,
    required this.remoteDocument,
    required this.message,
  });

  @override
  String toString() => message;
}

class SyncClientService {
  static const _defaultServerUrl = RuntimeConfig.syncServerUrl;
  static const _sessionId = 1;
  static const _deviceIdKey = 'sync_device_id';

  final AppDatabase _database;
  String serverUrl;

  String? _token;
  String? _userId;
  Future<void>? _initializationFuture;

  SyncClientService({
    required AppDatabase database,
    String? serverUrl,
  })  : _database = database,
        serverUrl = serverUrl ?? _resolveDefaultServerUrl();

  /// The embedded web build is served by the sync server itself, so it talks
  /// to the same origin (e.g. https://api.syncter.com) rather than the
  /// compile-time localhost default. Non-embedded variants keep the dart-define
  /// (or its `http://localhost:8080` default).
  static String _resolveDefaultServerUrl() {
    if (kIsWeb && AppRuntime.isEmbeddedWeb) {
      final origin = Uri.base.origin;
      if (origin.isNotEmpty && origin != 'null') {
        return origin;
      }
    }
    return _defaultServerUrl;
  }

  Future<String> getServerUrl() async {
    await _ensureInitialized();
    return serverUrl;
  }

  Future<void> setServerUrl(String url) async {
    await _ensureInitialized();
    serverUrl = url;
    await _upsertSession(serverUrl: url);
  }

  // ============================================================================
  // AUTHENTICATION
  // ============================================================================

  /// Sign up new user
  Future<AuthResponse> signup({
    required String email,
    required String password,
  }) async {
    try {
      await _ensureInitialized();
      final response = await http.post(
        Uri.parse('$serverUrl/api/v1/auth/signup'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      );

      if (response.statusCode == 201) {
        final data = jsonDecode(response.body);
        _userId = data['user_id'];
        _token = data['token'];
        await _saveToken(_token!, _userId!, data['email']);

        return AuthResponse(
          token: data['token'],
          userId: data['user_id'],
          email: data['email'],
          expiresAt: data['expires_at'],
        );
      } else {
        throw Exception('Signup failed: ${response.body}');
      }
    } catch (e) {
      throw Exception('Signup error: $e');
    }
  }

  /// Login existing user
  Future<AuthResponse> login({
    required String email,
    required String password,
  }) async {
    try {
      await _ensureInitialized();
      final response = await http.post(
        Uri.parse('$serverUrl/api/v1/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        _userId = data['user_id'];
        _token = data['token'];
        await _saveToken(_token!, _userId!, data['email']);

        return AuthResponse(
          token: data['token'],
          userId: data['user_id'],
          email: data['email'],
          expiresAt: data['expires_at'],
        );
      } else {
        throw Exception('Login failed: ${response.body}');
      }
    } catch (e) {
      throw Exception('Login error: $e');
    }
  }

  Future<void> _saveToken(String token, String userId, String email) async {
    await _upsertSession(token: token, userId: userId, email: email);
  }

  Future<AuthResponse?> tryRestoreSession() async {
    await _ensureInitialized();
    final session = await _sessionRow();
    final token = session?.token;
    final userId = session?.userId;
    final email = session?.email;

    if (token != null && userId != null && email != null) {
      _token = token;
      _userId = userId;
      // We don't have expiration saved, assume valid or handle 401 later
      return AuthResponse(
        token: token,
        userId: userId,
        email: email,
        expiresAt: session?.expiresAt ?? 0,
      );
    }
    return null;
  }

  Future<void> logout() async {
    await _ensureInitialized();
    await _upsertSession(
      token: null,
      userId: null,
      email: null,
      expiresAt: null,
    );
    _token = null;
    _userId = null;
  }

  Future<BackendOAuthStartResponse> startOAuth({
    required String provider,
    required String redirectUri,
    bool useCustomProviderCredentials = false,
    String? clientIdHint,
  }) async {
    final response = await _postAuthorized('/api/v1/oauth/start', {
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
    final response = await _postAuthorized('/api/v1/oauth/exchange', {
      'provider': provider,
      'state': state,
      'code': code,
    });
    return BackendOAuthTokenResponse.fromJson(response);
  }

  Future<BackendOAuthTokenResponse> refreshOAuthTokens({
    required String provider,
    required String refreshToken,
    String? clientIdHint,
  }) async {
    final response = await _postAuthorized('/api/v1/oauth/refresh', {
      'provider': provider,
      'refreshToken': refreshToken,
      if (clientIdHint != null && clientIdHint.trim().isNotEmpty)
        'clientIdHint': clientIdHint.trim(),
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
        'error':
            'Embedded local repository operations are only available from the embedded web build.',
        'code': 'EMBEDDED_ONLY',
      };
    }

    try {
      final request = http.Request(
        'POST',
        Uri.parse(_embeddedLocalRepositoryUrl(operation)),
      );
      request.headers['Content-Type'] = 'application/json';
      if (_token != null) {
        request.headers['Authorization'] = 'Bearer $_token';
      }
      if (payload != null) {
        request.body = jsonEncode(payload);
      }

      final streamed = await request.send();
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

  Future<Map<String, dynamic>> updateEmbeddedLocalOptimizationSettings({
    required int browseCacheMemoryCapMB,
  }) {
    return invokeEmbeddedLocalRepositoryOperation(
      'updateOptimizationSettings',
      payload: {'browseCacheMemoryCapMB': browseCacheMemoryCapMB},
    );
  }

  Future<SyncDocumentSnapshot> getSyncDocument(String kind) async {
    final response = await _getAuthorized(
      '/api/v1/sync/documents/${Uri.encodeComponent(kind.trim())}',
    );
    return SyncDocumentSnapshot.fromJson(response);
  }

  Future<SyncDocumentSnapshot> putSyncDocument({
    required String kind,
    required Map<String, dynamic> payload,
    int? baseVersion,
  }) async {
    await _ensureInitialized();
    final deviceId = await _getOrCreateDeviceId();
    final request = http.Request(
      'PUT',
      Uri.parse(
        '$serverUrl/api/v1/sync/documents/${Uri.encodeComponent(kind.trim())}',
      ),
    );
    request.headers.addAll({
      ..._authorizedHeaders(),
      'X-Restic-Device-ID': deviceId,
    });
    request.body = jsonEncode({
      'payload': payload,
      if (baseVersion != null) 'baseVersion': baseVersion,
    });

    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);
    final normalizedBody = response.body.trim();
    final parsed = normalizedBody.isEmpty
        ? const <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(normalizedBody) as Map);

    if (response.statusCode == 409) {
      throw SyncDocumentConflictException(
        kind: kind.trim(),
        remoteDocument: SyncDocumentSnapshot.fromJson(parsed),
        message: 'Sync conflict for ${kind.trim()}',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = (parsed['error'] as String?)?.trim();
      throw Exception(message?.isNotEmpty == true ? message : response.body);
    }

    return SyncDocumentSnapshot.fromJson(parsed);
  }

  // ============================================================================
  // OAUTH CREDENTIAL MIRROR  (device-to-device sync only)
  // ============================================================================

  /// Returns true when a valid session token is held in memory.
  bool get isLoggedIn => _token != null;

  /// Pushes encrypted OAuth credentials to the sync server so other devices
  /// owned by the same user can replay the local setup via [getOAuthCredentials].
  ///
  /// Must only be called AFTER local storage has already been written
  /// successfully. Callers should ignore any exceptions thrown here.
  Future<void> storeOAuthCredentials({
    required String provider,
    required String remoteName,
    required String rcloneConfig,
    required String repositoryName,
    required String repositoryPath,
    required String repositoryType,
    required String repositoryPassword,
    String? oauthToken,
    String? refreshToken,
    Map<String, dynamic>? backupConfig,
  }) async {
    await _ensureInitialized();
    if (_token == null) return;
    final deviceId = await _getOrCreateDeviceId();
    await http.post(
      Uri.parse('$serverUrl/api/v1/repositories/credentials'),
      headers: {..._authorizedHeaders(), 'X-Restic-Device-ID': deviceId},
      body: jsonEncode({
        'provider': provider,
        'remoteName': remoteName,
        'rcloneConfig': rcloneConfig,
        'oauthToken': oauthToken ?? '',
        'refreshToken': refreshToken ?? '',
        'repositoryName': repositoryName,
        'repositoryPath': repositoryPath,
        'repositoryType': repositoryType,
        'repositoryPassword': repositoryPassword,
        if (backupConfig != null) 'backupConfig': backupConfig,
      }),
    );
  }

  Future<void> deleteMirroredRepository(String remoteName) async {
    await _requestAuthorized(
      method: 'DELETE',
      path:
          '/api/v1/repositories/credentials/${Uri.encodeComponent(remoteName)}',
    );
  }

  /// Fetches credential mirrors stored by this account on the sync server.
  /// Used exclusively during new-device onboarding.
  Future<List<Map<String, dynamic>>> getOAuthCredentials() async {
    await _ensureInitialized();
    if (_token == null) return [];
    final response = await http.get(
      Uri.parse('$serverUrl/api/v1/repositories/credentials'),
      headers: _authorizedHeaders(contentType: null),
    );
    if (response.statusCode != 200) return [];
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final data = body['data'] as Map<String, dynamic>?;
    return List<Map<String, dynamic>>.from(
      (data?['credentials'] as List<dynamic>?) ?? [],
    );
  }

  Future<void> _ensureInitialized() {
    return _initializationFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    final session = await _sessionRow();
    if (session == null) {
      await _database
          .into(_database.syncSessions)
          .insert(
            SyncSessionsCompanion.insert(
              id: const Value(_sessionId),
              serverUrl: _resolveDefaultServerUrl(),
            ),
          );
      serverUrl = _resolveDefaultServerUrl();
      return;
    }

    serverUrl = session.serverUrl.trim().isEmpty
        ? _resolveDefaultServerUrl()
        : session.serverUrl;
    _token = session.token;
    _userId = session.userId;
  }

  String _embeddedLocalRepositoryUrl(String operation) {
    final encodedOperation = Uri.encodeComponent(operation.trim());
    return Uri.base
        .resolve('/api/v1/embedded/local-repository/$encodedOperation')
        .toString();
  }

  Map<String, String> _authorizedHeaders({
    String? contentType = 'application/json',
  }) {
    if (_token == null) {
      throw Exception('You must log in before using the sync backend');
    }

    return {
      if (contentType != null) 'Content-Type': contentType,
      'Authorization': 'Bearer $_token',
    };
  }

  Future<Map<String, dynamic>> _getAuthorized(String path) async {
    await _ensureInitialized();
    final response = await http.get(
      Uri.parse('$serverUrl$path'),
      headers: _authorizedHeaders(contentType: null),
    );
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _postAuthorized(
    String path,
    Map<String, dynamic> body,
  ) {
    return _requestAuthorized(method: 'POST', path: path, body: body);
  }

  Future<Map<String, dynamic>> _requestAuthorized({
    required String method,
    required String path,
    Map<String, dynamic>? body,
  }) async {
    await _ensureInitialized();

    final request = http.Request(method, Uri.parse('$serverUrl$path'));
    request.headers.addAll(_authorizedHeaders());
    if (body != null) {
      request.body = jsonEncode(body);
    }

    final streamed = await request.send();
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
    throw Exception(message?.isNotEmpty == true ? message : response.body);
  }

  Future<String> _getOrCreateDeviceId() async {
    final existing = await _readPreference(_deviceIdKey);
    if (existing != null && existing.trim().isNotEmpty) {
      return existing.trim();
    }

    final deviceId = const Uuid().v4();
    await _writePreference(_deviceIdKey, deviceId);
    return deviceId;
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _writePreference(String key, String value) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: key, value: value),
        );
  }

  Future<SyncSession?> _sessionRow() {
    return (_database.select(
      _database.syncSessions,
    )..where((table) => table.id.equals(_sessionId))).getSingleOrNull();
  }

  Future<void> _upsertSession({
    String? serverUrl,
    String? token,
    String? userId,
    String? email,
    int? expiresAt,
  }) async {
    final current = await _sessionRow();
    final nextServerUrl = (serverUrl ?? current?.serverUrl ?? this.serverUrl)
        .trim();
    await _database
        .into(_database.syncSessions)
        .insertOnConflictUpdate(
          SyncSessionsCompanion(
            id: const Value(_sessionId),
            serverUrl: Value(
              nextServerUrl.isEmpty ? _resolveDefaultServerUrl() : nextServerUrl,
            ),
            token: Value(token),
            userId: Value(userId),
            email: Value(email),
            expiresAt: Value(expiresAt),
          ),
        );
  }
}
