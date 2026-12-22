import 'package:flutter/foundation.dart';

/// Wait before a failed write is tried again, times the attempt.
@visibleForTesting
Duration retryWriteDelay = const Duration(seconds: 1);

/// Runs [write], a database write that must not be lost (how a job ended),
/// and tries again a few times when the database is locked or the disk full.
/// Gives up with a log line named [what], so the caller goes on either way.
Future<void> retryWrite(
  String what,
  Future<void> Function() write, {
  bool Function()? stopped,
}) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await write();
    } on Object catch (error) {
      if (attempt == 5 || (stopped?.call() ?? false)) {
        // The type only: the text may name a path.
        debugPrint('$what not saved: ${error.runtimeType}');
        return;
      }
      await Future<void>.delayed(retryWriteDelay * attempt);
    }
  }
}
