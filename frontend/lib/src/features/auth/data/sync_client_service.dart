import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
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

  /// The Go API uses snake_case (`user_id`, `expires_at`) while some older
  /// callers use camelCase. Accept both so a session is never lost to a
  /// field-name mismatch.
  factory AuthResponse.fromJson(Map<String, dynamic> json) {
    return AuthResponse(
      token: (json['token'] as String?)?.trim() ?? '',
      userId:
          (json['userId'] as String?)?.trim() ??
          (json['user_id'] as String?)?.trim() ??
          '',
      email: (json['email'] as String?)?.trim() ?? '',
      expiresAt: _intValue(json['expiresAt'] ?? json['expires_at']),
    );
  }
}

/// A stable, typed auth API failure. [message] is the backend's user-safe
/// message; [code] is the backend's machine-readable error code when present.
class AuthApiException implements Exception {
  const AuthApiException({
    required this.statusCode,
    required this.message,
    this.code,
  });

  final int statusCode;
  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Thrown by [SyncClientService.login] when the account requires MFA.
///
/// The challenge token is deliberately not part of [toString] so it cannot
/// leak into logs or crash reports.
class MfaRequiredException implements Exception {
  const MfaRequiredException(this.challenge);

  final MfaChallenge challenge;

  @override
  String toString() => 'Multi-factor authentication required';
}

class MfaChallenge {
  const MfaChallenge({
    required this.challengeToken,
    required this.methods,
    required this.expiresIn,
  });

  final String challengeToken;
  final List<String> methods;
  final int expiresIn;

  bool get hasTotp => methods.contains('totp');
  bool get hasEmail => methods.contains('email');
  bool get hasRecoveryCode => methods.contains('recovery_code');

  factory MfaChallenge.fromJson(Map<String, dynamic> json) {
    return MfaChallenge(
      challengeToken: (json['challengeToken'] as String?)?.trim() ?? '',
      methods: _stringList(json['methods']),
      expiresIn: (json['expiresIn'] as num?)?.toInt() ?? 0,
    );
  }
}

sealed class LoginOutcome {
  const LoginOutcome();
}

final class LoginAuthenticated extends LoginOutcome {
  const LoginAuthenticated(this.response);

  final AuthResponse response;
}

final class LoginMfaRequired extends LoginOutcome {
  const LoginMfaRequired(this.challenge);

  final MfaChallenge challenge;
}

class MfaStatus {
  const MfaStatus({
    required this.enabled,
    required this.methods,
    required this.totpEnabled,
    required this.emailEnabled,
    required this.recoveryCodesRemaining,
    this.emailVerified,
  });

  final bool enabled;
  final List<String> methods;
  final bool totpEnabled;
  final bool emailEnabled;
  final int recoveryCodesRemaining;

  /// Not exposed by the current API. When absent the UI must not claim the
  /// address is verified or unverified.
  final bool? emailVerified;

  factory MfaStatus.fromJson(Map<String, dynamic> json) {
    return MfaStatus(
      enabled: json['enabled'] == true,
      methods: _stringList(json['methods']),
      totpEnabled: json['totpEnabled'] == true,
      emailEnabled: json['emailEnabled'] == true,
      recoveryCodesRemaining:
          (json['recoveryCodesRemaining'] as num?)?.toInt() ?? 0,
      emailVerified: json['emailVerified'] is bool
          ? json['emailVerified'] as bool
          : null,
    );
  }

  MfaStatus copyWith({
    bool? enabled,
    List<String>? methods,
    bool? totpEnabled,
    bool? emailEnabled,
    int? recoveryCodesRemaining,
    bool? emailVerified,
  }) {
    return MfaStatus(
      enabled: enabled ?? this.enabled,
      methods: methods ?? this.methods,
      totpEnabled: totpEnabled ?? this.totpEnabled,
      emailEnabled: emailEnabled ?? this.emailEnabled,
      recoveryCodesRemaining:
          recoveryCodesRemaining ?? this.recoveryCodesRemaining,
      emailVerified: emailVerified ?? this.emailVerified,
    );
  }
}

class EmailStatus {
  const EmailStatus({
    required this.email,
    required this.verified,
    this.verifiedAt,
  });

  factory EmailStatus.fromJson(Map<String, dynamic> json) => EmailStatus(
    email: json['email']?.toString() ?? '',
    verified: json['verified'] as bool? ?? false,
    verifiedAt: DateTime.tryParse(json['verifiedAt']?.toString() ?? ''),
  );

  final String email;
  final bool verified;
  final DateTime? verifiedAt;
}

class TotpSetup {
  const TotpSetup({
    required this.secret,
    required this.otpauthUrl,
    required this.issuer,
    required this.account,
  });

  final String secret;
  final String otpauthUrl;
  final String issuer;
  final String account;

  factory TotpSetup.fromJson(Map<String, dynamic> json) {
    return TotpSetup(
      secret: (json['secret'] as String?)?.trim() ?? '',
      otpauthUrl: (json['otpauthUrl'] as String?)?.trim() ?? '',
      issuer: (json['issuer'] as String?)?.trim() ?? '',
      account: (json['account'] as String?)?.trim() ?? '',
    );
  }
}

class MfaRecoveryCodes {
  const MfaRecoveryCodes({required this.recoveryCodes, required this.count});

  final List<String> recoveryCodes;
  final int count;

  factory MfaRecoveryCodes.fromJson(Map<String, dynamic> json) {
    final codes = _stringList(json['recoveryCodes']);
    return MfaRecoveryCodes(
      recoveryCodes: codes,
      count: (json['count'] as num?)?.toInt() ?? codes.length,
    );
  }
}

class EmailVerificationSendResult {
  const EmailVerificationSendResult({
    required this.success,
    required this.alreadyVerified,
    required this.expiresIn,
  });

  final bool success;
  final bool alreadyVerified;
  final int expiresIn;

  factory EmailVerificationSendResult.fromJson(Map<String, dynamic> json) {
    return EmailVerificationSendResult(
      success: json['success'] != false,
      alreadyVerified: json['alreadyVerified'] == true,
      expiresIn: (json['expiresIn'] as num?)?.toInt() ?? 0,
    );
  }
}

class EmailVerificationResult {
  const EmailVerificationResult({
    required this.success,
    required this.verified,
    required this.alreadyVerified,
    required this.email,
  });

  final bool success;
  final bool verified;
  final bool alreadyVerified;
  final String email;

  factory EmailVerificationResult.fromJson(Map<String, dynamic> json) {
    return EmailVerificationResult(
      success: json['success'] != false,
      verified: json['verified'] == true,
      alreadyVerified: json['alreadyVerified'] == true,
      email: (json['email'] as String?)?.trim() ?? '',
    );
  }
}

class PasswordResetRequestResult {
  const PasswordResetRequestResult({
    required this.success,
    required this.message,
  });

  final bool success;
  final String message;

  factory PasswordResetRequestResult.fromJson(Map<String, dynamic> json) {
    return PasswordResetRequestResult(
      success: json['success'] != false,
      message: (json['message'] as String?)?.trim() ?? '',
    );
  }
}

class PasswordResetResult {
  const PasswordResetResult({required this.success, required this.message});

  final bool success;
  final String message;

  factory PasswordResetResult.fromJson(Map<String, dynamic> json) {
    return PasswordResetResult(
      success: json['success'] != false,
      message: (json['message'] as String?)?.trim() ?? '',
    );
  }
}

class SocialLoginStart {
  const SocialLoginStart({required this.url, required this.state});

  final String url;
  final String state;

  factory SocialLoginStart.fromJson(Map<String, dynamic> json) {
    return SocialLoginStart(
      url: (json['url'] as String?)?.trim() ?? '',
      state: (json['state'] as String?)?.trim() ?? '',
    );
  }
}

List<String> _stringList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<String>()
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

/// Deep-link query values arrive as strings; JSON values usually arrive as
/// numbers. Accept either for epoch fields.
int _intValue(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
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

/// Session fields persisted for the signed-in account. [AuthSessionStore] hides
/// whether that persistence is the app database (production) or memory (tests).
class AuthSessionData {
  const AuthSessionData({
    required this.serverUrl,
    this.token,
    this.userId,
    this.email,
    this.expiresAt,
  });

  final String serverUrl;
  final String? token;
  final String? userId;
  final String? email;
  final int? expiresAt;
}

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
    return AuthSessionData(
      serverUrl: row.serverUrl,
      token: row.token,
      userId: row.userId,
      email: row.email,
      expiresAt: row.expiresAt,
    );
  }

  @override
  Future<void> write(AuthSessionData session) {
    return _database
        .into(_database.syncSessions)
        .insertOnConflictUpdate(
          SyncSessionsCompanion(
            id: const Value(_sessionId),
            serverUrl: Value(session.serverUrl),
            token: Value(session.token),
            userId: Value(session.userId),
            email: Value(session.email),
            expiresAt: Value(session.expiresAt),
          ),
        );
  }
}

class SyncClientService {
  static const _defaultServerUrl = RuntimeConfig.syncServerUrl;
  static const _deviceIdKey = 'sync_device_id';

  final AppDatabase _database;
  final http.Client _http;
  final AuthSessionStore _sessionStore;
  String serverUrl;

  String? _token;
  String? _userId;

  /// Signed-in user id, when available.
  String? get userId => _userId;
  Future<void>? _initializationFuture;

  SyncClientService({
    required AppDatabase database,
    String? serverUrl,
    http.Client? httpClient,
    AuthSessionStore? sessionStore,
  }) : _database = database,
       _http = httpClient ?? http.Client(),
       _sessionStore = sessionStore ?? _DatabaseAuthSessionStore(database),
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
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl/api/v1/auth/signup'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );

    if (response.statusCode != 201) {
      throw _authApiError(response, fallback: 'Signup failed.');
    }

    final auth = AuthResponse.fromJson(_jsonObject(response));
    if (auth.token.isEmpty || auth.userId.isEmpty || auth.email.isEmpty) {
      throw const AuthApiException(
        statusCode: 500,
        message: 'The server returned an incomplete signup response.',
      );
    }
    await _storeAuthResponse(auth);
    return auth;
  }

  /// Login existing user.
  ///
  /// Throws [MfaRequiredException] when the account has MFA enabled. Callers
  /// that need to branch without exceptions should use [loginOutcome].
  Future<AuthResponse> login({
    required String email,
    required String password,
  }) async {
    final outcome = await loginOutcome(email: email, password: password);
    switch (outcome) {
      case LoginAuthenticated(:final response):
        return response;
      case LoginMfaRequired(:final challenge):
        throw MfaRequiredException(challenge);
    }
  }

  /// Performs the password step of login and reports whether a second factor is
  /// required. A successful password-only login is persisted exactly like
  /// [login]; an MFA challenge is not a session and is never persisted.
  Future<LoginOutcome> loginOutcome({
    required String email,
    required String password,
  }) async {
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl/api/v1/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );

    if (response.statusCode != 200) {
      throw _authApiError(response, fallback: 'Login failed.');
    }

    final json = _jsonObject(response);
    if (json['mfaRequired'] == true) {
      final challenge = MfaChallenge.fromJson(json);
      if (challenge.challengeToken.isEmpty) {
        throw const AuthApiException(
          statusCode: 500,
          message: 'The server returned an incomplete MFA challenge.',
        );
      }
      return LoginMfaRequired(challenge);
    }

    final auth = AuthResponse.fromJson(json);
    if (auth.token.isEmpty || auth.userId.isEmpty || auth.email.isEmpty) {
      throw const AuthApiException(
        statusCode: 500,
        message: 'The server returned an incomplete login response.',
      );
    }
    await _storeAuthResponse(auth);
    return LoginAuthenticated(auth);
  }

  /// Completes an MFA login challenge and persists the resulting session.
  Future<AuthResponse> verifyLoginMfa({
    required String challengeToken,
    required String code,
    required String method,
  }) async {
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl/api/v1/auth/login/mfa'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'challengeToken': challengeToken,
        'code': code,
        'method': method,
      }),
    );

    if (response.statusCode != 200) {
      throw _authApiError(
        response,
        fallback: 'The code could not be verified.',
      );
    }

    final auth = AuthResponse.fromJson(_jsonObject(response));
    if (auth.token.isEmpty || auth.userId.isEmpty || auth.email.isEmpty) {
      throw const AuthApiException(
        statusCode: 500,
        message: 'The server returned an incomplete login response.',
      );
    }
    await _storeAuthResponse(auth);
    return auth;
  }

  Future<MfaStatus> mfaStatus() async {
    final json = await _getAuthorized('/api/v1/auth/mfa');
    return MfaStatus.fromJson(json);
  }

  Future<EmailStatus> emailStatus() async {
    final json = await _getAuthorized('/api/v1/auth/email');
    return EmailStatus.fromJson(json);
  }

  Future<TotpSetup> startTotpSetup() async {
    final json = await _postAuthorized('/api/v1/auth/mfa/totp/setup', const {});
    return TotpSetup.fromJson(json);
  }

  Future<MfaStatus> enableTotp(String code) async {
    final json = await _postAuthorized('/api/v1/auth/mfa/totp/enable', {
      'code': code.trim(),
    });
    return MfaStatus.fromJson(json);
  }

  /// Disables the authenticator app. The server requires a TOTP code or a
  /// recovery code to authorize this.
  Future<MfaStatus> disableTotp({String? code}) async {
    final json = await _postAuthorized('/api/v1/auth/mfa/totp/disable', {
      if (code != null && code.trim().isNotEmpty) 'code': code.trim(),
    });
    return MfaStatus.fromJson(json);
  }

  /// Sends an email code for MFA.
  ///
  /// When [challengeToken] is supplied this works during login before a session
  /// exists. When omitted the current session is used.
  Future<void> sendMfaEmailCode({String? challengeToken}) async {
    await _ensureInitialized();
    final token = challengeToken?.trim() ?? '';
    final request = http.Request(
      'POST',
      Uri.parse('$serverUrl/api/v1/auth/mfa/email/send'),
    );
    request.headers['Content-Type'] = 'application/json';
    if (token.isEmpty && _token != null) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.body = jsonEncode({if (token.isNotEmpty) 'challengeToken': token});

    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode != 200) {
      throw _authApiError(
        response,
        fallback: 'The email code could not be sent.',
      );
    }
  }

  Future<MfaStatus> enableEmailMfa(String code) async {
    final json = await _postAuthorized('/api/v1/auth/mfa/email/enable', {
      'code': code.trim(),
    });
    return MfaStatus.fromJson(json);
  }

  Future<MfaStatus> disableEmailMfa(String code) async {
    final json = await _postAuthorized('/api/v1/auth/mfa/email/disable', {
      'code': code.trim(),
    });
    return MfaStatus.fromJson(json);
  }

  Future<MfaRecoveryCodes> regenerateRecoveryCodes() async {
    final json = await _postAuthorized(
      '/api/v1/auth/mfa/recovery-codes/regenerate',
      const {},
    );
    return MfaRecoveryCodes.fromJson(json);
  }

  Future<EmailVerificationSendResult> sendEmailVerification() async {
    final json = await _postAuthorized(
      '/api/v1/auth/email/verify/send',
      const {},
    );
    return EmailVerificationSendResult.fromJson(json);
  }

  Future<EmailVerificationResult> verifyEmail(String code) async {
    final json = await _postAuthorized('/api/v1/auth/email/verify', {
      'code': code.trim(),
    });
    return EmailVerificationResult.fromJson(json);
  }

  Future<PasswordResetRequestResult> requestPasswordReset(String email) async {
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl/api/v1/auth/password/reset/request'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email.trim()}),
    );
    if (response.statusCode != 200) {
      throw _authApiError(
        response,
        fallback: 'The reset code could not be requested.',
      );
    }
    return PasswordResetRequestResult.fromJson(_jsonObject(response));
  }

  Future<PasswordResetResult> resetPassword({
    required String email,
    required String code,
    required String password,
  }) async {
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl/api/v1/auth/password/reset'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': email.trim(),
        'code': code.trim(),
        'password': password,
      }),
    );
    if (response.statusCode != 200) {
      throw _authApiError(
        response,
        fallback: 'The password could not be reset.',
      );
    }
    return PasswordResetResult.fromJson(_jsonObject(response));
  }

  /// Builds the provider authorization URL. Social providers must be configured
  /// on the sync server; unconfigured providers return 503.
  Future<SocialLoginStart> startSocialLogin({
    required String provider,
    required String redirectUri,
  }) async {
    await _ensureInitialized();
    final uri = Uri.parse(
      '$serverUrl/api/v1/auth/social/${Uri.encodeComponent(provider.trim().toLowerCase())}/start',
    ).replace(queryParameters: {'redirectUri': redirectUri});
    final response = await _http.get(uri);
    if (response.statusCode != 200) {
      throw _authApiError(
        response,
        fallback: 'Social sign-in could not be started.',
      );
    }
    return SocialLoginStart.fromJson(_jsonObject(response));
  }

  /// Parses a social callback URI without touching the session.
  ///
  /// Returns null when the URI does not carry a session token. The server sends
  /// `token`, `user_id`, `email` and `expires_at`; camelCase is accepted too.
  static AuthResponse? parseSocialCallback(Uri uri) {
    final params = uri.queryParameters;
    final token = (params['token'] ?? '').trim();
    if (token.isEmpty) return null;
    final response = AuthResponse.fromJson(Map<String, dynamic>.from(params));
    if (response.userId.isEmpty || response.email.isEmpty) return null;
    return response;
  }

  /// Persists a social callback session exactly like a normal login.
  ///
  /// Returns null for an unrelated deep link. Callers must only invoke this
  /// while a social sign-in is in progress.
  Future<AuthResponse?> completeSocialCallback(Uri uri) async {
    final auth = parseSocialCallback(uri);
    if (auth == null) return null;
    await _ensureInitialized();
    await _storeAuthResponse(auth);
    return auth;
  }

  Future<void> _storeAuthResponse(AuthResponse auth) async {
    _userId = auth.userId;
    _token = auth.token;
    await _saveToken(auth.token, auth.userId, auth.email);
  }

  Future<void> _saveToken(String token, String userId, String email) async {
    await _upsertSession(token: token, userId: userId, email: email);
  }

  Future<AuthResponse?> tryRestoreSession() async {
    await _ensureInitialized();
    final session = await _sessionStore.read();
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

  Future<BackendOAuthTokenResponse> refreshOAuthTokens({
    required String provider,
    required String refreshToken,
    String? clientIdHint,
  }) async {
    final response = await _postPublic('/api/v1/oauth/refresh', {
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
      if (_token != null) {
        request.headers['Authorization'] = 'Bearer $_token';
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

    final streamed = await _http.send(request);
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

  /// Current session token for account-scoped APIs (vault sync, recovery).
  String? get authToken => _token;

  Future<String?> getAuthToken() async {
    await _ensureInitialized();
    return _token;
  }

  /// Pushes encrypted OAuth credentials to the sync server so other devices
  /// owned by the same user can replay the local setup via [getOAuthCredentials].
  ///
  /// Must only be called AFTER local storage has already been written
  /// successfully. Callers should ignore any exceptions thrown here.
  ///
  /// Restic backup keys are deliberately absent: they live in the local vault
  /// and must never travel to the sync server.
  Future<void> storeOAuthCredentials({
    required String provider,
    required String remoteName,
    required String rcloneConfig,
    required String repositoryName,
    required String repositoryPath,
    required String repositoryType,
    String? oauthToken,
    String? refreshToken,
    Map<String, dynamic>? backupConfig,
  }) async {
    await _ensureInitialized();
    if (_token == null) return;
    final deviceId = await _getOrCreateDeviceId();
    await _http.post(
      Uri.parse('$serverUrl/api/v1/repositories/credentials'),
      headers: {..._authorizedHeaders(), 'X-Restic-Device-ID': deviceId},
      body: jsonEncode(
        buildOAuthCredentialPayload(
          provider: provider,
          remoteName: remoteName,
          rcloneConfig: rcloneConfig,
          repositoryName: repositoryName,
          repositoryPath: repositoryPath,
          repositoryType: repositoryType,
          oauthToken: oauthToken,
          refreshToken: refreshToken,
          backupConfig: backupConfig,
        ),
      ),
    );
  }

  /// Builds the credential-mirror payload without any restic repository
  /// password. Kept separate so the wire format can be tested without a
  /// database or a live server.
  @visibleForTesting
  static Map<String, dynamic> buildOAuthCredentialPayload({
    required String provider,
    required String remoteName,
    required String rcloneConfig,
    required String repositoryName,
    required String repositoryPath,
    required String repositoryType,
    String? oauthToken,
    String? refreshToken,
    Map<String, dynamic>? backupConfig,
  }) {
    return {
      'provider': provider,
      'remoteName': remoteName,
      'rcloneConfig': rcloneConfig,
      'oauthToken': oauthToken ?? '',
      'refreshToken': refreshToken ?? '',
      'repositoryName': repositoryName,
      'repositoryPath': repositoryPath,
      'repositoryType': repositoryType,
      if (backupConfig != null) 'backupConfig': backupConfig,
    };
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
    final response = await _http.get(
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
    final session = await _sessionStore.read();
    if (session == null) {
      final url = _resolveDefaultServerUrl();
      await _sessionStore.write(AuthSessionData(serverUrl: url));
      serverUrl = url;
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
    final response = await _http.get(
      Uri.parse('$serverUrl$path'),
      headers: _authorizedHeaders(contentType: null),
    );
    return _decodeResponse(response);
  }

  Future<Map<String, dynamic>> _postPublic(
    String path,
    Map<String, dynamic> body,
  ) async {
    await _ensureInitialized();
    final response = await _http.post(
      Uri.parse('$serverUrl$path'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    if (response.statusCode == 204) return const <String, dynamic>{};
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

    final streamed = await _http.send(request);
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 204) {
      return const <String, dynamic>{};
    }

    return _decodeResponse(response);
  }

  Map<String, dynamic> _jsonObject(http.Response response) {
    final normalizedBody = response.body.trim();
    if (normalizedBody.isEmpty) return const <String, dynamic>{};
    final decoded = jsonDecode(normalizedBody);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw AuthApiException(
      statusCode: response.statusCode,
      message: 'The server returned an unexpected response.',
    );
  }

  AuthApiException _authApiError(
    http.Response response, {
    required String fallback,
  }) {
    var message = fallback;
    String? code;
    try {
      final payload = _jsonObject(response);
      final serverMessage = (payload['error'] as String?)?.trim();
      if (serverMessage != null && serverMessage.isNotEmpty) {
        message = serverMessage;
      }
      code = (payload['code'] as String?)?.trim();
      if (code != null && code.isEmpty) code = null;
    } on Object {
      // Keep the fallback for non-JSON error bodies.
    }
    return AuthApiException(
      statusCode: response.statusCode,
      message: message,
      code: code,
    );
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

  Future<void> _upsertSession({
    String? serverUrl,
    String? token,
    String? userId,
    String? email,
    int? expiresAt,
  }) async {
    final current = await _sessionStore.read();
    final nextServerUrl = (serverUrl ?? current?.serverUrl ?? this.serverUrl)
        .trim();
    await _sessionStore.write(
      AuthSessionData(
        serverUrl: nextServerUrl.isEmpty
            ? _resolveDefaultServerUrl()
            : nextServerUrl,
        token: token,
        userId: userId,
        email: email,
        expiresAt: expiresAt,
      ),
    );
  }
}
