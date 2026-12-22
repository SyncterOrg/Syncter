import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/vault/vault_providers.dart';

part 'used_without_account.g.dart';

/// Whether the person chose to use this device without an account: its vault
/// has a recovery key that they saved and that still works. A vault made for
/// an account keeps a key nobody has seen. The browser has no vault.
@riverpod
Future<bool> usedWithoutAccount(Ref ref) async {
  if (kIsWeb) return false;
  ref.watch(vaultGateControllerProvider);
  final vault = ref.read(engineVaultProvider);
  final status = await vault.status();
  if (!status.open || status.recoveryKeyUnconfirmed == true) return false;
  return vault.localRecoveryKeyWorks();
}
