import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../activity/application/job_results.dart';
import '../../app_lock/application/app_lock_controller.dart';
import '../../auth/data/sync_client_service.dart';
import '../../files/application/files_providers.dart';
import '../../files/data/locations_service.dart';
import '../../settings/application/webdav_server_provider.dart';
import '../data/engine_account.dart';
import 'account_status_provider.dart';
import 'workspace_providers.dart';

part 'account_sign_out.g.dart';

/// Removes what this device still knows of the account's files: their names and
/// the copies of opened ones. The account has ended here either way, so nobody
/// waits for it and a failure is only logged.
Future<void> forgetFilesOfAccount(LocationsService files) async {
  try {
    await files.forgetAll();
  } on Object catch (error) {
    debugPrint('[AccountSignOut] files not forgotten: ${error.runtimeType}');
  }
}

/// Shows Personal again once no account is left: its workspaces are gone, and
/// a new storage or backup would still go into the one shown last.
Future<void> leaveSpaceOfAccount(ActiveSpace space) async {
  try {
    await space.select('');
  } on Object catch (error) {
    // The account has ended: a choice that was not saved is no failure.
    debugPrint('[AccountSignOut] space not reset: ${error.runtimeType}');
  }
}

/// Turns the app lock off once no key is left on this device. The vault's
/// recovery key was never shown to a person with an account, so nobody could
/// get past a forgotten PIN any more. Nobody waits for it: a key store can hang.
Future<void> turnOffLockOfAccount(AppLockController lock) async {
  try {
    await lock.turnOff();
  } on Object catch (error) {
    debugPrint('[AccountSignOut] app lock stays on: ${error.runtimeType}');
  }
}

/// Signs this device out of the account. The value is true while a sign-out
/// runs; one runs at a time.
@Riverpod(keepAlive: true)
class AccountSignOut extends _$AccountSignOut {
  @override
  bool build() => false;

  /// Throws the engine's refusal (keys that are only on this device, no
  /// connection); the person stays signed in then.
  Future<void> run() async {
    if (state) return;
    state = true;
    try {
      final toldServer = await ref
          .read(engineAccountProvider)
          .signOutThisDevice();
      // The engine stopped the server; this drops its address from the app.
      ref.read(webDavServerProvider.notifier).stop().ignore();
      await leaveSpaceOfAccount(ref.read(activeSpaceProvider.notifier));
      await ref.read(vaultGateControllerProvider.notifier).refresh();
      ref.invalidate(engineAccountStatusProvider);
      ref.invalidate(syncServerUrlProvider);
      unawaited(forgetFilesOfAccount(ref.read(locationsServiceProvider)));
      unawaited(
        turnOffLockOfAccount(ref.read(appLockControllerProvider.notifier)),
      );
      if (!toldServer) {
        unawaited(
          ref
              .read(jobResultsProvider.notifier)
              .report(
                message: 'Signed out on this device only',
                sub:
                    'The server could not be reached. Your other devices may '
                    'still list this one: sign it out there too.',
                type: ToneToastType.warning,
              ),
        );
      }
    } finally {
      state = false;
    }
  }
}
