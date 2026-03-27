import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:drift/drift.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';

part 'sync_client_service.g.dart';

@riverpod
SyncClientService syncClientService(Ref ref) {
  return SyncClientService(
    database: ref.watch(appDatabaseProvider),
  );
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

class SyncClientService {
  static const _defaultServerUrl = 'http://localhost:8080';
  static const _sessionId = 1;

  final AppDatabase _database;
  String serverUrl;

  String? _token;
  String? _userId;
  Future<void>? _initializationFuture;

  SyncClientService({
    required AppDatabase database,
    this.serverUrl = _defaultServerUrl,
  }) : _database = database;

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
    await _upsertSession(token: null, userId: null, email: null, expiresAt: null);
    _token = null;
    _userId = null;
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
    required String encryptedRcloneConfig,
    required String encryptedOAuthToken,
    required String encryptedRefreshToken,
  }) async {
    await _ensureInitialized();
    if (_token == null) return;
    await http.post(
      Uri.parse('$serverUrl/api/v1/repositories/credentials'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $_token',
      },
      body: jsonEncode({
        'provider': provider,
        'remoteName': remoteName,
        'encryptedRcloneConfig': encryptedRcloneConfig,
        'encryptedOAuthToken': encryptedOAuthToken,
        'encryptedRefreshToken': encryptedRefreshToken,
      }),
    );
  }

  /// Fetches credential mirrors stored by this account on the sync server.
  /// Used exclusively during new-device onboarding.
  Future<List<Map<String, dynamic>>> getOAuthCredentials() async {
    await _ensureInitialized();
    if (_token == null) return [];
    final response = await http.get(
      Uri.parse('$serverUrl/api/v1/repositories/credentials'),
      headers: {'Authorization': 'Bearer $_token'},
    );
    if (response.statusCode != 200) return [];
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final data = body['data'] as Map<String, dynamic>?;
    return List<Map<String, dynamic>>.from(
        (data?['credentials'] as List<dynamic>?) ?? []);
  }

  Future<void> _ensureInitialized() {
    return _initializationFuture ??= _initialize();
  }

  Future<void> _initialize() async {
    final session = await _sessionRow();
    if (session == null) {
      await _database.into(_database.syncSessions).insert(
        SyncSessionsCompanion.insert(
          id: const Value(_sessionId),
          serverUrl: _defaultServerUrl,
        ),
      );
      serverUrl = _defaultServerUrl;
      return;
    }

    serverUrl = session.serverUrl.trim().isEmpty
        ? _defaultServerUrl
        : session.serverUrl;
    _token = session.token;
    _userId = session.userId;
  }

  Future<SyncSession?> _sessionRow() {
    return (_database.select(_database.syncSessions)
          ..where((table) => table.id.equals(_sessionId)))
        .getSingleOrNull();
  }

  Future<void> _upsertSession({
    String? serverUrl,
    String? token,
    String? userId,
    String? email,
    int? expiresAt,
  }) async {
    final current = await _sessionRow();
    final nextServerUrl = (serverUrl ?? current?.serverUrl ?? this.serverUrl).trim();
    await _database.into(_database.syncSessions).insertOnConflictUpdate(
      SyncSessionsCompanion(
        id: const Value(_sessionId),
        serverUrl: Value(
          nextServerUrl.isEmpty ? _defaultServerUrl : nextServerUrl,
        ),
        token: Value(token),
        userId: Value(userId),
        email: Value(email),
        expiresAt: Value(expiresAt),
      ),
    );
  }
}
