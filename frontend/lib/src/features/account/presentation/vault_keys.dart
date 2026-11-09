import 'package:flutter/widgets.dart';

/// Stable identifiers for the vault onboarding surfaces.
///
/// Keys describe the action rather than the layout so the presentation can be
/// reshaped without breaking tests or accessibility tooling.
abstract final class VaultKeys {
  static const createPassword = ValueKey('vault.create.password');
  static const createConfirm = ValueKey('vault.create.confirm');
  static const createRecovery = ValueKey('vault.create.recovery');
  static const createSubmit = ValueKey('vault.create.submit');

  static const recoveryCode = ValueKey('vault.recovery.code');
  static const recoveryCopy = ValueKey('vault.recovery.copy');
  static const recoverySaved = ValueKey('vault.recovery.saved');
  static const recoveryContinue = ValueKey('vault.recovery.continue');

  static const unlockPassword = ValueKey('vault.unlock.password');
  static const unlockSubmit = ValueKey('vault.unlock.submit');
  static const unlockUseRecovery = ValueKey('vault.unlock.use-recovery');
  static const unlockRecoveryCode = ValueKey('vault.unlock.recovery-code');
  static const unlockRecoverySubmit = ValueKey('vault.unlock.recovery-submit');
  static const unlockUsePassword = ValueKey('vault.unlock.use-password');

  static const securityNewPassword = ValueKey('vault.security.new-password');
  static const securityConfirmPassword = ValueKey(
    'vault.security.confirm-password',
  );
  static const securityChangePassword = ValueKey(
    'vault.security.change-password',
  );
  static const securityRecoveryAction = ValueKey(
    'vault.security.recovery-action',
  );
  static const securityConfirmRemove = ValueKey(
    'vault.security.confirm-remove',
  );
  static const securityLock = ValueKey('vault.security.lock');
  static const securityPasskeyAction = ValueKey(
    'vault.security.passkey-action',
  );
}
