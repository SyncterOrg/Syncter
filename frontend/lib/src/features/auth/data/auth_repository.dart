import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/user.dart';
import 'sync_client_service.dart';

part 'auth_repository.g.dart';

/// Result of the password step of login: either a signed-in user or a
/// challenge that still needs a second factor.
sealed class AuthLoginOutcome {
  const AuthLoginOutcome();
}

final class AuthLoginSuccess extends AuthLoginOutcome {
  const AuthLoginSuccess(this.user);

  final User user;
}

final class AuthLoginMfaRequired extends AuthLoginOutcome {
  const AuthLoginMfaRequired(this.challenge);

  final MfaChallenge challenge;
}

class AuthRepository {
  final SyncClientService _syncClient;

  AuthRepository({required SyncClientService syncClient})
    : _syncClient = syncClient;

  Future<User> login(String email, String password) async {
    final response = await _syncClient.login(email: email, password: password);
    return _userFrom(response);
  }

  /// Starts login without throwing for an MFA-enabled account.
  Future<AuthLoginOutcome> startLogin(String email, String password) async {
    final outcome = await _syncClient.loginOutcome(
      email: email,
      password: password,
    );
    switch (outcome) {
      case LoginAuthenticated(:final response):
        return AuthLoginSuccess(_userFrom(response));
      case LoginMfaRequired(:final challenge):
        return AuthLoginMfaRequired(challenge);
    }
  }

  Future<User> verifyLoginMfa({
    required String challengeToken,
    required String code,
    required String method,
  }) async {
    final response = await _syncClient.verifyLoginMfa(
      challengeToken: challengeToken,
      code: code,
      method: method,
    );
    return _userFrom(response);
  }

  /// Completes a social sign-in from an app deep link. Returns null when the
  /// URI is unrelated, so a stray link cannot sign the user in.
  Future<User?> completeSocialSignIn(Uri uri) async {
    final response = await _syncClient.completeSocialCallback(uri);
    if (response == null) return null;
    return _userFrom(response);
  }

  Future<User> signUp(String email, String password, String name) async {
    final response = await _syncClient.signup(email: email, password: password);
    return User(id: response.userId, email: response.email, name: name);
  }

  Future<void> logout() async {
    await _syncClient.logout();
  }

  Future<User?> restoreSession() async {
    final response = await _syncClient.tryRestoreSession();
    if (response != null) {
      return _userFrom(response);
    }
    return null;
  }

  User _userFrom(AuthResponse response) {
    return User(
      id: response.userId,
      email: response.email,
      name: 'User', // Name not available in the current response
    );
  }
}

@riverpod
AuthRepository authRepository(Ref ref) {
  final syncClient = ref.watch(syncClientServiceProvider);
  return AuthRepository(syncClient: syncClient);
}
