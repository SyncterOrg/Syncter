import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/application/other_device_backups.dart';
import '../application/account_pass_runner.dart';
import '../application/account_status_provider.dart';
import '../data/engine_account.dart';

/// The route that opens an account flow (sign in, sign up). The flow may push
/// more screens on top; when it ends it closes this route too and shows the
/// screen that opened it.
Route<void> accountFlowRoute(WidgetBuilder builder) =>
    _AccountFlowRoute(builder: builder);

class _AccountFlowRoute extends MaterialPageRoute<void> {
  _AccountFlowRoute({required super.builder});

  /// [completeAccountFlow] closed it, so nothing is left to do.
  bool ended = false;

  @override
  void didComplete(void result) {
    if (!ended) {
      final container = ProviderScope.containerOf(
        navigator!.context,
        listen: false,
      );
      unawaited(_afterLeaving(container));
    }
    super.didComplete(result);
  }
}

/// A person can go back while the engine still signs this device in. The engine
/// answers once that is over, and a device that is signed in by then goes on as
/// after a restart. Otherwise it would stay on the first-run page, where each
/// new sign-in is refused.
Future<void> _afterLeaving(ProviderContainer container) async {
  final status = await _signedInStatus(container);
  if (status == null) return;
  await _readAgain(container, keysMissing: !status.bundleOpen);
}

/// The status of a device that is signed in and can go on, otherwise null.
Future<EngineAccountStatus?> _signedInStatus(
  ProviderContainer container,
) async {
  try {
    final status = await container.read(engineAccountProvider).status();
    final open =
        status.signedIn && status.emailVerified && !status.sessionExpired;
    return open ? status : null;
  } on Object catch (error) {
    debugPrint('[AccountFlow] status failed: ${error.runtimeType}');
    return null;
  }
}

/// The same for a page of a flow, on which the person comes back from a page
/// that can sign in too: it ends the flow.
Future<void> endFlowWhenSignedIn(BuildContext context, WidgetRef ref) async {
  final status = await _signedInStatus(
    ProviderScope.containerOf(context, listen: false),
  );
  // Not when the flow has ended by itself meanwhile.
  if (status == null || !context.mounted) return;
  if (ModalRoute.isCurrentOf(context) != true) return;
  await completeAccountFlow(
    ref,
    Navigator.of(context),
    keysMissing: !status.bundleOpen,
  );
}

/// The vault gate re-reads the device state (opens the app when the keys are
/// here), and so does everything that depends on the account.
Future<void> _readAgain(
  ProviderContainer container, {
  required bool keysMissing,
}) async {
  await container.read(vaultGateControllerProvider.notifier).refresh();
  container.read(accountKeysMissingProvider.notifier).set(keysMissing);
  container.invalidate(engineAccountStatusProvider);
  container.invalidate(syncServerUrlProvider);
  container.invalidate(otherDeviceBackupsProvider);
}

/// Ends an account flow: the app reads the account again and the account
/// screens close. A flow that was not opened with [accountFlowRoute] ends on
/// the first screen. [keysMissing] when this device is signed in without the
/// account's keys.
Future<void> completeAccountFlow(
  WidgetRef ref,
  NavigatorState navigator, {
  bool keysMissing = false,
}) async {
  // A closing screen may drop its ref during the wait; the container stays.
  final container = ProviderScope.containerOf(navigator.context, listen: false);
  await _readAgain(container, keysMissing: keysMissing);
  if (!navigator.mounted) return;
  var entryClosed = false;
  navigator.popUntil((route) {
    if (route.isFirst || entryClosed) return true;
    if (route is _AccountFlowRoute) {
      entryClosed = true;
      route.ended = true;
    }
    return false;
  });
}
