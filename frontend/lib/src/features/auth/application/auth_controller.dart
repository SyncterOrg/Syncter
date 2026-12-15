import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../data/auth_repository.dart';
import '../data/sync_client_service.dart';
import '../domain/user.dart';

part 'auth_controller.g.dart';

@riverpod
class AuthController extends _$AuthController {
  bool _busy = false;

  @override
  FutureOr<User?> build() async {
    // Try to restore session
    final user = await ref.read(authRepositoryProvider).restoreSession();
    return user;
  }

  /// Password-only login kept for existing call sites. Throws
  /// [MfaRequiredException] when a second factor is needed; use [startLogin]
  /// to branch without exceptions.
  Future<void> login(String email, String password) async {
    final outcome = await startLogin(email, password);
    if (outcome is AuthLoginMfaRequired) {
      throw MfaRequiredException(outcome.challenge);
    }
  }

  /// Runs the password step and exposes an MFA challenge without treating it as
  /// an error. A challenge is not a session, so state stays signed out.
  Future<AuthLoginOutcome> startLogin(String email, String password) async {
    if (_busy) {
      throw const AuthApiException(
        statusCode: 409,
        message: 'A sign-in is already in progress.',
      );
    }
    _busy = true;
    state = const AsyncValue.loading();
    try {
      final outcome = await ref
          .read(authRepositoryProvider)
          .startLogin(email, password);
      state = switch (outcome) {
        AuthLoginSuccess(:final user) => AsyncValue.data(user),
        AuthLoginMfaRequired() => const AsyncValue.data(null),
      };
      return outcome;
    } on Object catch (error, stackTrace) {
      state = AsyncValue.error(error, stackTrace);
      rethrow;
    } finally {
      _busy = false;
    }
  }

  /// Verifies a second factor and persists the session exactly like a normal
  /// login. On failure the existing signed-out state is kept so the caller can
  /// show a code-specific error without flashing the login error behind it.
  Future<User> verifyLoginMfa({
    required String challengeToken,
    required String code,
    required String method,
  }) async {
    if (_busy) {
      throw const AuthApiException(
        statusCode: 409,
        message: 'A sign-in is already in progress.',
      );
    }
    _busy = true;
    state = const AsyncValue.loading();
    try {
      final user = await ref
          .read(authRepositoryProvider)
          .verifyLoginMfa(
            challengeToken: challengeToken,
            code: code,
            method: method,
          );
      state = AsyncValue.data(user);
      return user;
    } on Object {
      state = const AsyncValue.data(null);
      rethrow;
    } finally {
      _busy = false;
    }
  }

  /// Adopts a session delivered by a social provider callback. Returns null for
  /// an unrelated deep link.
  Future<User?> completeSocialSignIn(Uri uri) async {
    final user = await ref
        .read(authRepositoryProvider)
        .completeSocialSignIn(uri);
    if (user != null) {
      state = AsyncValue.data(user);
    }
    return user;
  }

  Future<void> signUp(String email, String password, String name) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(authRepositoryProvider).signUp(email, password, name),
    );
  }

  Future<void> logout() async {
    final previous = state;
    state = const AsyncValue.loading();
    try {
      await ref.read(authRepositoryProvider).logout();
      state = const AsyncValue.data(null);
    } on Object {
      // A failed sign-out keeps the session: restore the signed-in view so
      // the user can retry instead of being left in a loading state.
      state = previous;
      rethrow;
    }
  }
}

/// User-facing copy for auth failures. Backend auth errors are already written
/// for humans, but the stable `code` lets us keep the most important ones short
/// and specific.
String authUserMessage(Object error, {required String fallback}) {
  if (error is AuthApiException) {
    switch (error.code) {
      case 'invalid_code':
        return 'That code was not accepted. Check it and try again.';
      case 'code_expired':
        return 'That code has expired. Request a new one.';
      case 'too_many_attempts':
        return 'Too many incorrect attempts. Request a new code.';
      case 'rate_limited':
        return 'Too many requests. Wait a moment and try again.';
      case 'invalid_challenge':
        return 'This sign-in attempt has expired. Go back and sign in again.';
      case 'email_delivery_failed':
        return 'This server could not send the email. Try another method or try later.';
      case 'provider_not_configured':
        return 'This social sign-in provider is not set up on this server.';
      case 'unsupported_provider':
        return 'That social sign-in provider is not supported.';
      case 'weak_password':
        return 'Use at least 8 characters for your new password.';
      case 'mfa_not_enabled':
        return 'Turn on two-factor authentication before generating recovery codes.';
      case 'totp_not_enabled':
        return 'The authenticator app is not enabled.';
      case 'totp_already_enabled':
        return 'The authenticator app is already on.';
      case 'totp_setup_required':
        return 'Start authenticator setup again, then enter the new code.';
      case 'account_exists':
        return 'An account with that email already exists. Sign in and link this provider instead.';
      case 'email_not_verified':
        return 'That provider did not return a verified email address.';
    }
    if (error.statusCode == 429) {
      return 'Too many requests. Wait a moment and try again.';
    }
    if (error.statusCode >= 500) {
      return fallback;
    }
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  return uiErrorMessage(error, fallback: fallback);
}
