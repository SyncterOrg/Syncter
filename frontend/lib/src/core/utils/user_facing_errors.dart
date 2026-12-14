/// Maps an unexpected error to calm, specific, user-facing copy.
///
/// The UI never shows raw exception text: restic/FFI/network internals read
/// as malfunction on privacy-critical screens. Full technical detail stays in
/// logs (providers and controllers already debugPrint the raw error) and in
/// the optional "Details" disclosure built on [uiErrorDetails].
/// Whether [error] is the user stopping an operation (engine code CANCELLED),
/// not a failure. Go's own "context canceled" is spelled differently.
bool isCancelledError(Object error) =>
    error.toString().toLowerCase().contains('cancelled');

String uiErrorMessage(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
}) {
  if (isCancelledError(error)) {
    return 'Cancelled.';
  }
  final text = error.toString().toLowerCase();
  if (text.contains('timeout') || text.contains('timed out')) {
    return 'That took too long and timed out. Check your connection and try again.';
  }
  if (text.contains('wrong_password') ||
      text.contains('wrong password') ||
      text.contains('invalid password') ||
      text.contains('incorrect password') ||
      text.contains('auth_error') ||
      text.contains('authentication failed')) {
    return 'That password is incorrect for this repository.';
  }
  if (text.contains('repository_locked') ||
      text.contains('repository locked') ||
      text.contains('locked by another')) {
    return 'The repository is busy with another operation. Wait a moment and try again.';
  }
  if (text.contains('not_initialized') ||
      text.contains('repository_does_not_exist') ||
      text.contains('repository does not exist') ||
      text.contains('not a restic repository') ||
      text.contains('unknown repository')) {
    return 'That repository could not be opened. Check that it exists and that the location is correct.';
  }
  if (text.contains('no such file or directory') ||
      text.contains('file not found') ||
      text.contains('directory not found')) {
    return 'That folder could not be found. Choose another destination and try again.';
  }
  if (text.contains('incomplete_source_data') ||
      text.contains('incomplete source data')) {
    return 'Some source files changed while the backup was running. Try again, or exclude files that are being written.';
  }
  if (text.contains('restore_error')) {
    return 'The restore could not be completed. Check the destination folder and try again.';
  }
  if (text.contains('load_error') ||
      text.contains('invalid_id') ||
      text.contains('invalid snapshot')) {
    return 'That restore point could not be opened. Refresh the list and choose another one.';
  }
  if (text.contains('io_error') || text.contains('blob_error')) {
    return 'Some files could not be written. Check the destination folder, free space, and permissions, then try again.';
  }
  if (text.contains('repo_error')) {
    return 'The repository could not be opened. Check its location and password, then try again.';
  }
  if (text.contains('unauthor') ||
      text.contains('invalid token') ||
      text.contains('session expired')) {
    return 'Your sign-in has expired or is invalid. Sign in again and retry.';
  }
  if (text.contains('no internet') ||
      text.contains('network') ||
      text.contains('socket') ||
      text.contains('connection refused') ||
      text.contains('connection failed') ||
      text.contains('failed to connect') ||
      text.contains('host unreachable')) {
    return 'Could not reach the service. Check your connection and try again.';
  }
  if (text.contains('permission denied') ||
      text.contains('access denied') ||
      text.contains('forbidden')) {
    return 'Access was denied. Check the credentials or permissions and try again.';
  }
  if (text.contains('no space') ||
      text.contains('disk full') ||
      text.contains('insufficient storage')) {
    return 'There is not enough space on the destination. Free up space and try again.';
  }
  if (text.contains('no repository')) {
    return 'No repository is selected. Choose a repository and try again.';
  }
  if (text.contains('unsupported_platform') ||
      text.contains('not available in this') ||
      text.contains('only available in the')) {
    return 'This action is not available in this version of the app. Open Syncter on a supported platform and try again.';
  }
  if (text.contains('cancel')) {
    return 'The operation was cancelled.';
  }
  if (text.contains('not found') || text.contains('not_found')) {
    return 'That item could not be found. It may have been removed or renamed.';
  }
  if (text.contains('already exists')) {
    return 'That name is already in use. Choose a different one.';
  }
  return fallback;
}

/// Raw diagnostic text for the optional "Details" disclosure in `ErrorView`.
///
/// Only show this behind an explicit expansion. It is intentionally verbatim
/// so support can match it against logs without retyping a sanitized version.
String uiErrorDetails(Object error) => error.toString();
