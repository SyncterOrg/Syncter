/// Maps an unexpected error to calm, specific, user-facing copy.
///
/// The UI never shows raw exception text: restic/FFI/network internals read
/// as malfunction on privacy-critical screens. Full technical detail stays in
/// logs (providers and controllers already debugPrint the raw error).
String uiErrorMessage(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
}) {
  final text = error.toString().toLowerCase();
  if (text.contains('timeout') || text.contains('timed out')) {
    return 'That took too long and timed out. Check your connection and try again.';
  }
  if (text.contains('no internet') ||
      text.contains('network') ||
      text.contains('socket') ||
      text.contains('connection refused') ||
      text.contains('host unreachable')) {
    return 'Could not reach the service. Check your connection and try again.';
  }
  if (text.contains('unauthor') ||
      text.contains('invalid token') ||
      text.contains('session expired')) {
    return 'Your sign-in has expired or is invalid. Sign in again and retry.';
  }
  if (text.contains('permission denied') ||
      text.contains('access denied') ||
      text.contains('forbidden')) {
    return 'Access was denied. Check the credentials or permissions and try again.';
  }
  if (text.contains('wrong password') ||
      text.contains('invalid password') ||
      text.contains('incorrect password')) {
    return 'That password is incorrect for this repository.';
  }
  if (text.contains('not found')) {
    return 'That item could not be found. It may have been removed or renamed.';
  }
  if (text.contains('already exists')) {
    return 'That name is already in use. Choose a different one.';
  }
  if (text.contains('no space') || text.contains('disk full')) {
    return 'There is not enough space on the destination. Free up space and try again.';
  }
  return fallback;
}
