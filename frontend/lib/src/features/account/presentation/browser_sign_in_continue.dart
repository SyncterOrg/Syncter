import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../application/browser_sign_in_controller.dart';
import '../application/passkey_flows.dart';
import '../application/passkey_providers.dart';
import '../data/engine_account.dart';
import '../data/passkey_platform_base.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'add_device_screen.dart';
import 'gate_ui.dart';
import 'recovery_key_screen.dart';

abstract final class BrowserContinueKeys {
  static const code = ValueKey('account.browser.code');
  static const verify = ValueKey('account.browser.verify');
  static const passkey = ValueKey('account.browser.passkey');
}

/// Takes a finished browser sign-in through the steps the password sign-in
/// has: the new account's recovery key, the two-step code, and the email code
/// for an unverified address. Returns the step still to finish, or null when
/// the flow has already ended.
Future<AccountSignInStep?> settleBrowserSignIn(
  BuildContext context,
  WidgetRef ref,
  BrowserSignInOutcome outcome,
) async {
  final step = outcome.step;
  final recoveryKey = step.recoveryKey;
  if (recoveryKey != null) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (routeContext) => RecoveryKeyScreen(
          recoveryKey: recoveryKey,
          allowBack: false,
          onContinue: () async {
            final navigator = Navigator.of(routeContext);
            await ref.read(engineAccountProvider).confirmRecoveryKeySaved();
            if (!navigator.mounted) return;
            await completeAccountFlow(ref, navigator);
          },
        ),
      ),
    );
    return null;
  }
  if (step.mfaRequired) {
    if (!context.mounted) return null;
    final done = await Navigator.of(context).push<AccountSignInStep>(
      MaterialPageRoute<AccountSignInStep>(
        builder: (_) => BrowserTwoStepScreen(methods: step.methods),
      ),
    );
    return done;
  }
  if (outcome.emailCodeNeeded) {
    if (!context.mounted) return null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const BrowserEmailCodeScreen()),
    );
    return null;
  }
  return step;
}

/// Ends a browser sign-in once its keys are settled: this device adds itself
/// by approval when the keys are not here, then the account flow closes.
Future<void> finishBrowserSignInStep(
  BuildContext context,
  WidgetRef ref,
  AccountSignInStep step,
) async {
  if (!step.bundleOpen) {
    final approved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const AddDeviceScreen()),
    );
    if (!context.mounted) return;
    if (approved != true) return;
  }
  if (!context.mounted) return;
  await completeAccountFlow(ref, Navigator.of(context));
}

/// The two-step code for a browser sign-in. Pops with the finished step.
class BrowserTwoStepScreen extends ConsumerStatefulWidget {
  const BrowserTwoStepScreen({super.key, required this.methods});

  final List<String> methods;

  @override
  ConsumerState<BrowserTwoStepScreen> createState() =>
      _BrowserTwoStepScreenState();
}

class _BrowserTwoStepScreenState extends ConsumerState<BrowserTwoStepScreen> {
  final _code = TextEditingController();
  late String _method = widget.methods.contains('totp')
      ? 'totp'
      : (widget.methods.isEmpty ? 'totp' : widget.methods.first);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final step = await ref
          .read(engineAccountProvider)
          .signInMfa(code: code, method: _method);
      if (!mounted) return;
      Navigator.of(context).pop(step);
    } on Object catch (error) {
      debugPrint('[BrowserTwoStepScreen] code failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't verify the code. Try again.",
        );
      });
    }
  }

  /// The second step with a passkey. A cancelled prompt returns to this
  /// screen's choices.
  Future<void> _usePasskey() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final step = await signInWithPasskeyFlow(
        engine: ref.read(engineAccountProvider),
        platform: ref.read(passkeyPlatformProvider),
        abort: PasskeyAbort(),
      );
      if (step == null) return;
      if (!mounted) return;
      Navigator.of(context).pop(step);
    } on Object catch (error) {
      debugPrint('[BrowserTwoStepScreen] passkey failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign you in with a passkey. Try again.",
        );
      });
    }
  }

  Future<void> _useEmail() async {
    setState(() {
      _method = 'email';
      _code.clear();
      _error = null;
    });
    try {
      await ref.read(engineAccountProvider).signInEmailCode();
    } on Object catch (error) {
      debugPrint('[BrowserTwoStepScreen] email code failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't send the code. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final byEmail = _method == 'email';
    return ToneGateScaffold(
      title: 'Two-step verification',
      subtitle: byEmail
          ? 'Enter the code we emailed you.'
          : 'Enter the 6-digit code from your authenticator app.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: BrowserContinueKeys.code,
            controller: _code,
            label: 'Code',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 6,
            autofocus: true,
            errorText: _error,
            onFieldSubmitted: (_) => _verify(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: BrowserContinueKeys.verify,
            label: 'Verify',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _verify,
          ),
          if (widget.methods.contains('passkey') &&
              ref.watch(passkeyPlatformProvider).supported) ...[
            const SizedBox(height: 16),
            ToneGateLink(
              key: BrowserContinueKeys.passkey,
              label: 'Use a passkey',
              alignEnd: true,
              bottomGap: 0,
              onTap: _busy ? null : () => unawaited(_usePasskey()),
            ),
          ],
          if (!byEmail && widget.methods.contains('email')) ...[
            const SizedBox(height: 16),
            ToneGateLink(
              label: 'Use email code instead',
              alignEnd: true,
              bottomGap: 0,
              onTap: _useEmail,
            ),
          ],
        ],
      ),
    );
  }
}

/// The email code for an address the provider did not verify. The engine
/// finishes setup with it; a recovery key, if one is made, is shown next.
class BrowserEmailCodeScreen extends ConsumerStatefulWidget {
  const BrowserEmailCodeScreen({super.key});

  @override
  ConsumerState<BrowserEmailCodeScreen> createState() =>
      _BrowserEmailCodeScreenState();
}

class _BrowserEmailCodeScreenState
    extends ConsumerState<BrowserEmailCodeScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      final key = await ref.read(engineAccountProvider).confirmEmail(code);
      if (!mounted) return;
      if (key == null) {
        await completeAccountFlow(ref, navigator);
        return;
      }
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (routeContext) => RecoveryKeyScreen(
            recoveryKey: key,
            allowBack: false,
            onContinue: () async {
              final inner = Navigator.of(routeContext);
              await ref.read(engineAccountProvider).confirmRecoveryKeySaved();
              if (!inner.mounted) return;
              await completeAccountFlow(ref, inner);
            },
          ),
        ),
      );
    } on Object catch (error) {
      debugPrint('[BrowserEmailCodeScreen] code failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't verify the code. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Check your email',
      subtitle: 'Enter the 6-digit code we sent to your email.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: BrowserContinueKeys.code,
            controller: _code,
            label: 'Code',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 6,
            autofocus: true,
            errorText: _error,
            onFieldSubmitted: (_) => _verify(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: BrowserContinueKeys.verify,
            label: 'Verify',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _verify,
          ),
        ],
      ),
    );
  }
}
