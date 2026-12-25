import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/vault/vault_providers.dart';
import '../../files/application/files_providers.dart';
import '../data/engine_account.dart';
import 'account_sign_out.dart';
import 'account_status_provider.dart';
import 'backup_list_cleaner.dart';
import 'workspace_providers.dart';

part 'account_session_ended.g.dart';

/// Follows the engine's word that this device's session is over.
///
/// With the keys still here ([EngineAccountStatus.sessionExpired]) the app
/// stays open: the account status is read again, and the app asks the person to
/// sign in. When the keys are gone as well, the app goes to first run once, and
/// the value is true while that screen owes the person the "This session ended"
/// notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.
@Riverpod(keepAlive: true)
class AccountSessionEnded extends _$AccountSessionEnded {
  bool _checking = false;

  @override
  bool build() {
    final subscription = ref
        .watch(engineAccountProvider)
        .sessionEnds
        .listen((end) => _end(wiped: end.wiped));
    ref.onDispose(subscription.cancel);
    ref.listen(vaultGateControllerProvider, (previous, next) {
      if (next != VaultGateState.uninitialized) state = false;
    });
    return false;
  }

  Future<void> _end({required bool wiped}) async {
    if (_checking ||
        ref.read(vaultGateControllerProvider) == VaultGateState.uninitialized) {
      return;
    }
    _checking = true;
    try {
      final status = await ref.read(engineAccountProvider).status();
      if (!ref.mounted) return;
      ref.invalidate(engineAccountStatusProvider);
      if (status.sessionExpired) return;
    } on Object catch (error) {
      debugPrint('[AccountSessionEnded] status failed: ${error.runtimeType}');
      if (!ref.mounted) return;
      ref.invalidate(engineAccountStatusProvider);
    } finally {
      _checking = false;
    }
    state = true;
    rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(vaultGateControllerProvider.notifier).showFirstRun();
    unawaited(forgetFilesOfAccount(ref.read(locationsServiceProvider)));
    unawaited(leaveSpaceOfAccount(ref.read(activeSpaceProvider.notifier)));
    if (wiped) unawaited(_forgetBackups(ref.read(backupListCleanerProvider)));
  }

  /// Another device wiped this one: the names of the account's backups go too.
  Future<void> _forgetBackups(BackupListCleaner cleaner) async {
    try {
      await cleaner.forgetWithoutKeys();
    } on Object catch (error) {
      debugPrint('[AccountSessionEnded] list stays: ${error.runtimeType}');
    }
  }
}
