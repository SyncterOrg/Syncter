import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/vault/vault_providers.dart';
import '../data/engine_account.dart';
import 'account_status_provider.dart';

part 'account_session_ended.g.dart';

/// Routes the app to first run once when the engine drops this device's keys
/// and session. Its value is true while the first-run screen owes the person
/// the "This session ended" notice.
///
/// Once the app is on first run, later answers of the same kind do nothing,
/// so a pass and a screen that fail together show the notice once.
@Riverpod(keepAlive: true)
class AccountSessionEnded extends _$AccountSessionEnded {
  @override
  bool build() {
    final subscription = ref
        .watch(engineAccountProvider)
        .sessionEnds
        .listen((_) => _end());
    ref.onDispose(subscription.cancel);
    ref.listen(vaultGateControllerProvider, (previous, next) {
      if (next != VaultGateState.uninitialized) state = false;
    });
    return false;
  }

  void _end() {
    if (ref.read(vaultGateControllerProvider) == VaultGateState.uninitialized) {
      return;
    }
    state = true;
    ref.invalidate(engineAccountStatusProvider);
    rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(vaultGateControllerProvider.notifier).showFirstRun();
  }
}
