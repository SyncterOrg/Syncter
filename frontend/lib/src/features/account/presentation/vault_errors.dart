import '../../../core/vault/vault_models.dart';

/// The create screen only exposes calm, actionable copy. A raw
/// [VaultException] never reaches the widget tree.
String vaultCreateErrorCopy(Object error) {
  if (error is! VaultException) {
    return 'Your Syncter password could not be created. Try again.';
  }
  return switch (error.code) {
    'vault_exists' => 'A Syncter password already exists on this device.',
    'password_too_short' => 'Use at least 12 characters.',
    _ => 'Your Syncter password could not be created. Try again.',
  };
}

/// Unlock failures are deliberately generic for wrong credentials: the same
/// message covers a bad password and a bad recovery code, so the screen never
/// hints at which half of the secret was wrong.
String vaultUnlockErrorCopy(Object error, {required bool recovery}) {
  if (error is! VaultException) {
    return 'Your backups could not be unlocked. Try again.';
  }
  return switch (error.code) {
    'vault_bad_credentials' => 'That password or recovery code is incorrect.',
    'recovery_bad_code' || 'recovery_bad_checksum' =>
      'That recovery code is not valid. Check it and try again.',
    'recovery_not_configured' =>
      'No recovery code is set up on this device. Use your password instead.',
    'vault_uninitialized' => 'No Syncter password is set up on this device.',
    'vault_corrupt' =>
      "Syncter's saved keys on this device could not be read. Try again, or "
          'set up from your account.',
    _ =>
      recovery
          ? 'That recovery code could not unlock your backups. Try again.'
          : 'That password could not unlock your backups. Try again.',
  };
}

String vaultPasswordChangeErrorCopy(Object error) {
  if (error is VaultException) {
    return switch (error.code) {
      'password_too_short' => 'Use at least 12 characters.',
      'vault_locked' => 'Unlock your backups before changing the password.',
      _ => 'Your password could not be changed. Try again.',
    };
  }
  return 'Your password could not be changed. Try again.';
}

String vaultRecoveryErrorCopy(Object error, {required bool enabling}) {
  if (error is VaultException && error.code == 'vault_locked') {
    return 'Unlock your backups before changing the recovery code.';
  }
  return enabling
      ? 'A recovery code could not be created. Try again.'
      : 'The recovery code could not be removed. Try again.';
}
