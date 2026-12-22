import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/application/other_device_backups.dart';
import '../application/account_pass_runner.dart';
import '../application/account_status_provider.dart';

const _entryName = 'account-flow';

/// The route that opens an account flow (sign in, sign up). The flow may push
/// more screens on top; when it ends it closes this route too and shows the
/// screen that opened it.
Route<void> accountFlowRoute(WidgetBuilder builder) => MaterialPageRoute<void>(
  settings: const RouteSettings(name: _entryName),
  builder: builder,
);

/// Ends an account flow: the vault gate re-reads the device state (opens the
/// app when the keys are here), and the account screens close. A flow that was
/// not opened with [accountFlowRoute] ends on the first screen.
Future<void> completeAccountFlow(
  WidgetRef ref,
  NavigatorState navigator,
) async {
  // A closing screen may drop its ref during the wait; the container stays.
  final container = ProviderScope.containerOf(navigator.context, listen: false);
  await container.read(vaultGateControllerProvider.notifier).refresh();
  container.read(accountKeysMissingProvider.notifier).set(false);
  container.invalidate(engineAccountStatusProvider);
  container.invalidate(syncServerUrlProvider);
  container.invalidate(otherDeviceBackupsProvider);
  if (!navigator.mounted) return;
  var entryClosed = false;
  navigator.popUntil((route) {
    if (route.isFirst || entryClosed) return true;
    entryClosed = route.settings.name == _entryName;
    return false;
  });
}
