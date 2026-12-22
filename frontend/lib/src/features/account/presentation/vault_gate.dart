import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../application/account_session_ended.dart';
import 'first_run_screen.dart';
import 'recovery_key_screen.dart';
import 'vault_gate_screens.dart';

/// Whether the vault gate keeps the app content hidden right now. Widgets that
/// must follow the gate watch [vaultGateControllerProvider] instead.
bool vaultGateBlocksApp(WidgetRef ref) {
  return ref.read(vaultGateControllerProvider) != VaultGateState.unlocked;
}

/// Guards the app content behind the local vault.
///
/// The gate is mounted inside [AppRoot]'s home tree so the shell, the desktop
/// title bar and background services keep their normal lifecycle.
class VaultGate extends ConsumerWidget {
  const VaultGate({super.key, required this.child});

  /// The application content shown once the vault is open.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(vaultGateControllerProvider);
    return switch (state) {
      VaultGateState.checking => const SizedBox.shrink(),
      VaultGateState.uninitialized => FirstRunScreen(
        sessionEnded: ref.watch(accountSessionEndedProvider),
      ),
      VaultGateState.locked => const VaultLockedScreen(),
      VaultGateState.recoveryKey => _PendingRecoveryKey(),
      VaultGateState.unlocked => child,
    };
  }
}

class _PendingRecoveryKey extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(vaultGateControllerProvider.notifier);
    final key = notifier.pendingRecoveryKey;
    if (key == null) return const SizedBox.shrink();
    return RecoveryKeyScreen(
      recoveryKey: key,
      onContinue: notifier.confirmRecoveryKeySaved,
    );
  }
}
