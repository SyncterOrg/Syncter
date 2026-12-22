import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/vault/vault_providers.dart';
import 'account_status_provider.dart';

part 'recovery_key_unsaved.g.dart';

/// Whether the recovery key in use was never saved by the person: the
/// account's key when signed in, else this device's own.
@riverpod
Future<bool> recoveryKeyUnsaved(Ref ref) async {
  final account = await ref.watch(engineAccountStatusProvider.future);
  if (account.signedIn) return account.recoveryKeyUnconfirmed;
  if (kIsWeb) return false;
  ref.watch(vaultGateControllerProvider);
  final vault = await ref.read(engineVaultProvider).status();
  return vault.recoveryKeyUnconfirmed ?? false;
}
