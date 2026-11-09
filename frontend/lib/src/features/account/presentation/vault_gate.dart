import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import 'vault_create_screen.dart';
import 'vault_unlock_screen.dart';

/// Reads the current gate state, or `null` when the host did not install a
/// [VaultService].
///
/// `main()` always installs the vault before `runApp`; the fallback only keeps
/// bare hosts (such as the widget smoke test) usable instead of crashing on
/// every frame.
VaultGateState? maybeVaultGateState(WidgetRef ref) {
  try {
    return ref.watch(vaultGateControllerProvider);
  } on Object {
    return null;
  }
}

/// Whether the foreground app is currently gated.
///
/// Bare hosts without a vault are treated as unlocked, matching [VaultGate].
bool vaultGateBlocksApp(WidgetRef ref) {
  final state = maybeVaultGateState(ref);
  return state != null && state != VaultGateState.unlocked;
}

/// Guards every repository and onboarding surface behind the local vault.
///
/// The gate is mounted inside [AppRoot]'s home tree so the shell, the desktop
/// title bar and background services keep their normal lifecycle when the
/// vault locks or unlocks.
class VaultGate extends ConsumerWidget {
  const VaultGate({super.key, required this.child});

  /// The application content shown once the vault is unlocked.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = maybeVaultGateState(ref);
    if (state == null) return child;

    return switch (state) {
      VaultGateState.uninitialized => const VaultCreateScreen(),
      VaultGateState.locked => const VaultUnlockScreen(),
      VaultGateState.unlocked => child,
    };
  }
}
