import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../application/account_status_provider.dart';

/// Ends an account flow: the vault gate re-reads the device state (opens the
/// app when the keys are here), and the account screens close.
Future<void> completeAccountFlow(
  WidgetRef ref,
  NavigatorState navigator,
) async {
  await ref.read(vaultGateControllerProvider.notifier).refresh();
  ref.invalidate(engineAccountStatusProvider);
  navigator.popUntil((route) => route.isFirst);
}
