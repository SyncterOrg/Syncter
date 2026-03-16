import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'sync_client_service.g.dart';

@riverpod
SyncClientService syncClientService(Ref ref) {
  return SyncClientService(
    serverUrl: 'http://localhost:8080',
    secureStorage: const FlutterSecureStorage(),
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
  String serverUrl;
  final FlutterSecureStorage _secureStorage;

  String? _token;
  String? _userId;

  SyncClientService({
    required this.serverUrl,
    required FlutterSecureStorage secureStorage,
  }) : _secureStorage = secureStorage;

  Future<void> setServerUrl(String url) async {
    serverUrl = url;
    await _secureStorage.write(key: 'sync_server_url', value: url);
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
    await _secureStorage.write(key: 'sync_token', value: token);
    await _secureStorage.write(key: 'sync_user_id', value: userId);
    await _secureStorage.write(key: 'sync_email', value: email);
  }

  Future<AuthResponse?> tryRestoreSession() async {
    final token = await _secureStorage.read(key: 'sync_token');
    final userId = await _secureStorage.read(key: 'sync_user_id');
    final email = await _secureStorage.read(key: 'sync_email');

    if (token != null && userId != null && email != null) {
      _token = token;
      _userId = userId;
      // We don't have expiration saved, assume valid or handle 401 later
      return AuthResponse(
        token: token,
        userId: userId,
        email: email,
        expiresAt: 0,
      );
    }
    return null;
  }

  Future<void> logout() async {
    await _secureStorage.delete(key: 'sync_token');
    await _secureStorage.delete(key: 'sync_user_id');
    await _secureStorage.delete(key: 'sync_email');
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
  /// Must only be called AFTER local storage (FlutterSecureStorage + rclone
  /// config) has already been written successfully.  Callers should ignore any
  /// exceptions thrown here.
  Future<void> storeOAuthCredentials({
    required String provider,
    required String remoteName,
    required String encryptedRcloneConfig,
    required String encryptedOAuthToken,
    required String encryptedRefreshToken,
  }) async {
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
}
