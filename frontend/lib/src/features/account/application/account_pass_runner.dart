import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../data/engine_account.dart';
import 'backup_list_cleaner.dart';

part 'account_pass_runner.g.dart';

/// Runs the engine's account pass at app start and on resume. One pass runs at
/// a time: a call made while one runs does nothing, so the start and resume
/// calls never stack.
class AccountPassRunner {
  AccountPassRunner(this._account, {this.onBackupsGone, this.onKeysMissing});

  final EngineAccount _account;

  /// Gets the backups of the workspaces this account is no longer in.
  final Future<void> Function(List<String> backupIds)? onBackupsGone;

  /// Gets whether this signed-in device has no copy of the account's keys.
  final void Function(bool missing)? onKeysMissing;

  bool _running = false;

  bool get running => _running;

  /// Runs one pass. Returns false when a pass was already running. Errors are
  /// logged and not thrown: the next start or resume tries again.
  Future<bool> run() async {
    if (_running) return false;
    _running = true;
    try {
      final result = await _account.pass();
      onKeysMissing?.call(false);
      await onBackupsGone?.call(result.removedBackupIds);
    } on Object catch (error) {
      debugPrint('[AccountPassRunner] pass failed: ${error.runtimeType}');
      if (error is FfiException &&
          (error.code == 'device_copy_missing' ||
              error.code == 'bundle_locked')) {
        onKeysMissing?.call(true);
      }
    } finally {
      _running = false;
    }
    return true;
  }
}

/// Kept for the app's life, so the start and resume calls share one runner.
@Riverpod(keepAlive: true)
AccountPassRunner accountPassRunner(Ref ref) {
  return AccountPassRunner(
    ref.read(engineAccountProvider),
    onBackupsGone: ref.read(backupListCleanerProvider).forget,
    onKeysMissing: (missing) =>
        ref.read(accountKeysMissingProvider.notifier).set(missing),
  );
}

/// True while this device is signed in but has no copy of the account's keys:
/// it must be added with another device, the recovery key or the password.
@Riverpod(keepAlive: true)
class AccountKeysMissing extends _$AccountKeysMissing {
  @override
  bool build() => false;

  void set(bool missing) => state = missing;
}
