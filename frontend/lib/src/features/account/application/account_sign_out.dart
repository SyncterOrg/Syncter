import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/vault/vault_providers.dart';
import '../../auth/data/sync_client_service.dart';
import '../data/engine_account.dart';
import 'account_status_provider.dart';
import 'workspace_providers.dart';

part 'account_sign_out.g.dart';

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
      await ref.read(engineAccountProvider).signOutThisDevice();
      try {
        await ref.read(activeSpaceProvider.notifier).select('');
      } on Object catch (error) {
        // The device is signed out: a choice that was not saved is no failure.
        debugPrint('[AccountSignOut] space not reset: ${error.runtimeType}');
      }
      await ref.read(vaultGateControllerProvider.notifier).refresh();
      ref.invalidate(engineAccountStatusProvider);
      ref.invalidate(syncServerUrlProvider);
    } finally {
      state = false;
    }
  }
}
