import '../../../core/ffi/repository.dart' show FfiException;

/// Copy for an account failure. Engine codes map to fixed app text; the
/// engine's own human text is used only for the codes that carry it.
String accountErrorText(Object error, {required String fallback}) {
  if (error is! FfiException) return fallback;
  return switch (error.code) {
    'invalid_credentials' =>
      'You could not be signed in. Check your details and try again.',
    'invalid_code' => 'The code could not be verified. Check it and try again.',
    'code_expired' => 'That code has expired. Send a new code.',
    'too_many_attempts' =>
      'Too many attempts. Wait a while, then use a new code.',
    'rate_limited' => 'Too many tries. Try again later.',
    'password_too_short' => 'Use at least 12 characters for your password.',
    'password_wrong' => "That password doesn't open your account keys.",
    'recovery_key_invalid' =>
      "That doesn't look like a recovery key. Check it and try again.",
    'recovery_key_wrong' => "That recovery key doesn't match this account.",
    'email_taken' || 'email_invalid' || 'network_error' => _engineText(error),
    'no_mfa_pending' => 'This sign-in has ended. Sign in again.',
    'code_required' => 'Enter the code to continue.',
    'mfa_required' => 'Enter a two-step code to continue.',
    'second_step_required' => 'Enter a code to continue.',
    'start_over_not_needed' =>
      'A way to open your keys is still on this device. Use it instead.',
    'other_device_signed_in' =>
      'Another device still has your keys. Sign it out first.',
    'grant_expired' => 'This took too long. Sign out and use "Forgot password" to set a new one.',
    'grant_used' => 'This was already used. Sign in again.',
    'approval_expired' => 'This request expired.',
    'approval_not_found' => 'This request is no longer open.',
    'approval_resolved' => 'This request was already answered.',
    'device_name_invalid' => 'Use 1 to 64 characters for the name.',
    'passkey_name_invalid' => 'Use 1 to 64 characters for the name.',
    'passkey_prf_wrong' => "That passkey doesn't open your account keys.",
    'passkey_copy_failed' => "The passkey was added, but it can't open backups yet. Add it again to open backups.",
    'passkey_not_found' => 'That passkey is no longer on your account.',
    'passkey_exists' => 'That passkey is already on your account.',
    'passkey_expired' => 'This took too long. Try again.',
    'passkey_app_not_linked' =>
      "Passkeys don't work in this app with this server yet. Use the web app.",
    'passkey_not_on_device' => 'No passkey for this account is on this phone.',
    'passkey_no_provider' =>
      'This phone has no app that keeps passkeys. Turn one on in its settings.',
    'security_key_paused' => 'Too many wrong PINs. Take the security key out, put it back in and try again.',
    'security_key_blocked' =>
      'This security key is locked after too many wrong PINs. Use another way.',
    'previous_keys_not_found' => "That key doesn't open any older backups.",
    'session_ended' => 'This session ended. Sign in again.',
    'owns_workspaces' => 'Hand over your workspaces first.',
    'workspace_name_invalid' => 'Use 1 to 64 characters for the name.',
    'owner_must_hand_over' => 'Hand over ownership before you leave.',
    'owner_required' => 'Only the owner can do that.',
    'permission_denied' => "Your role doesn't allow that.",
    'member_changed' =>
      'Somebody changed this member. Check the list and try again.',
    'removed_from_workspace' => 'An admin removed you from this workspace. Ask for a new invite by email.',
    'key_generation_conflict' ||
    'generation_conflict' => 'The team key just changed. Try again.',
    'handover_resolved' =>
      "This can't be taken back any more. Change your password. If it doesn't "
          'work, sign out and use "Forgot password".',
    'session_check_failed' ||
    'sign_in_failed' ||
    'workspace_read_failed' => fallback,
    'member_not_found' => 'That person is no longer in this workspace.',
    'not_pending_approval' => 'This person was already approved.',
    'role_invalid' => "That role doesn't exist. Choose another.",
    'role_name_invalid' => 'Use 1 to 40 characters for the name.',
    'role_name_taken' => 'A role with that name already exists.',
    'role_in_use' => 'People or open invites still have this role. Give them another one first.',
    'permission_invalid' => "That permission doesn't exist.",
    'policy_invalid' => "That setting isn't allowed. Choose another.",
    'two_factor_not_enabled' =>
      'Turn on two-step sign-in on your account first.',
    'approver_missing' => 'Choose who approves first.',
    'approver_key_missing' => "That approver hasn't finished joining yet.",
    'approval_not_required' => 'This restore needs no approval.',
    'approver_required' => 'Only a named approver can answer this.',
    'cannot_approve_own_request' => "You can't approve your own request.",
    'request_resolved' => 'This request was already answered.',
    'request_pending' => 'This restore is still waiting for approval.',
    'request_denied' => 'An admin declined this restore.',
    'request_not_found' => 'This request is no longer open.',
    'workspace_not_found' => "This workspace isn't available any more.",
    'invite_not_found' =>
      'This invite was already used or turned off. Ask for a new one.',
    'invite_expired' => 'This invite has expired. Ask for a new one.',
    'already_member' => 'They are already in this workspace.',
    'two_factor_required' =>
      'Turn on two-step verification to join this workspace.',
    'workspace_has_members' =>
      'Other people are still in this workspace. Remove them or hand it over.',
    'policy_changed' =>
      'Somebody changed the policies. Check them and try again.',
    'different_account' =>
      'This device is signed in to another account. Sign out first.',
    'no_password' => 'This account has no password.',
    'second_device_required' => 'Sign in on another device first.',
    'passkey_prompt_failed' ||
    'UNSUPPORTED_PLATFORM' ||
    'FFI_ERROR' => fallback,
    _ => _engineText(error, fallback: fallback),
  };
}

String _engineText(FfiException error, {String? fallback}) {
  final text = error.message.trim();
  if (text.isEmpty) return fallback ?? "Couldn't finish that. Try again.";
  return text;
}

/// Entered-password rule: the engine's account rule, 12 characters after
/// trimming.
bool accountPasswordLongEnough(String password) => password.trim().length >= 12;
