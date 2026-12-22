import '../../../core/utils/user_facing_errors.dart';
import '../data/sync_client_service.dart';

/// User-facing copy for auth failures from the server's account routes. The
/// stable `code` keeps the common ones short and specific.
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
      case 'email_delivery_failed':
        return 'This server could not send the email. Try another method or try later.';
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
