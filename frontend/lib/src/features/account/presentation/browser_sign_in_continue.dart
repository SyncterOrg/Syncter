import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/browser_sign_in_controller.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'add_device_screen.dart';
import 'recovery_key_screen.dart';
import 'second_step_screen.dart';
import 'sign_up_screen.dart';

/// Takes a finished browser sign-in through the steps the password sign-in
/// has: the two-step code, and the email code for an unverified address.
/// Returns the step still to finish, or null when the flow has already ended.
Future<AccountSignInStep?> settleBrowserSignIn(
  BuildContext context,
  WidgetRef ref,
  BrowserSignInOutcome outcome,
) async {
  final step = outcome.step;
  if (step.mfaRequired) {
    if (!context.mounted) return null;
    final done = await Navigator.of(context).push<AccountSignInStep>(
      MaterialPageRoute<AccountSignInStep>(
        builder: (routeContext) => SecondStepScreen(
          methods: step.methods,
          onSignedIn: (finished) async =>
              Navigator.of(routeContext).pop(finished),
          onBack: () => Navigator.of(routeContext).maybePop(),
        ),
      ),
    );
    return done;
  }
  if (outcome.emailCodeNeeded) {
    if (!context.mounted) return null;
    await openEmailCodeScreen(context, ref);
    return null;
  }
  return step;
}

/// The email code screen for the account that is signed in here with an address
/// nobody confirmed yet. It ends the account flow itself.
Future<void> openEmailCodeScreen(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context);
  var email = '';
  try {
    email = (await ref.read(engineAccountProvider).status()).email;
  } on Object catch (error) {
    debugPrint('[AccountFlow] status failed: ${error.runtimeType}');
  }
  if (!navigator.mounted) return;
  await navigator.push<void>(
    MaterialPageRoute<void>(builder: (_) => SignUpScreen(confirmEmail: email)),
  );
}

/// Settles the account's keys after a sign-in. Keys that this sign-in made come
/// with a recovery key, which is shown as at sign-up; keys that are not here
/// are asked for. Returns true once they are open and false when the person
/// went back. Null means the email had to be confirmed first; that screen ends
/// the flow.
Future<bool?> openKeysAfterSignIn(
  BuildContext context,
  WidgetRef ref,
  AccountSignInStep step,
) async {
  final navigator = Navigator.of(context);
  final recoveryKey = step.recoveryKey;
  if (recoveryKey != null && recoveryKey.isNotEmpty) {
    final saved = await navigator.push<bool>(
      MaterialPageRoute<bool>(
        builder: (routeContext) => RecoveryKeyScreen(
          recoveryKey: recoveryKey,
          allowBack: false,
          onContinue: () async {
            await ref.read(engineAccountProvider).confirmRecoveryKeySaved();
            if (routeContext.mounted) Navigator.of(routeContext).pop(true);
          },
        ),
      ),
    );
    return saved ?? false;
  }
  if (step.bundleOpen) return true;
  try {
    final status = await ref.read(engineAccountProvider).status();
    if (status.signedIn && !status.emailVerified && context.mounted) {
      await openEmailCodeScreen(context, ref);
      return null;
    }
  } on Object catch (error) {
    debugPrint('[AccountFlow] status failed: ${error.runtimeType}');
  }
  if (!navigator.mounted) return false;
  final approved = await navigator.push<bool>(
    MaterialPageRoute<bool>(builder: (_) => const AddDeviceScreen()),
  );
  return approved ?? false;
}

/// Ends a browser sign-in once its keys are settled: this device adds itself
/// by approval when the keys are not here, then the account flow closes.
Future<void> finishBrowserSignInStep(
  BuildContext context,
  WidgetRef ref,
  AccountSignInStep step,
) async {
  if (await openKeysAfterSignIn(context, ref, step) != true) return;
  if (!context.mounted) return;
  await completeAccountFlow(ref, Navigator.of(context));
}
