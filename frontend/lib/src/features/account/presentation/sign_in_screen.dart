import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/browser_sign_in_controller.dart';
import '../application/passkey_flows.dart';
import '../application/passkey_providers.dart';
import '../data/browser_sign_in_transport.dart';
import '../data/engine_account.dart';
import '../data/passkey_platform_base.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'add_device_screen.dart';
import 'browser_sign_in_buttons.dart';
import 'browser_sign_in_continue.dart';
import 'forgot_password_screen.dart';
import 'gate_ui.dart';

abstract final class SignInKeys {
  static const email = ValueKey('account.sign-in.email');
  static const password = ValueKey('account.sign-in.password');
  static const continueButton = ValueKey('account.sign-in.continue');
  static const tapNumber = ValueKey('account.sign-in.tap-number');
  static const code = ValueKey('account.sign-in.code');
  static const verify = ValueKey('account.sign-in.verify');
  static const movedContinue = ValueKey('account.sign-in.moved-continue');
  static const forgot = ValueKey('account.sign-in.forgot');
  static const passkey = ValueKey('account.sign-in.passkey');
}

enum _SignInStage { form, code, moved }

/// Sign in with the account email and password, the two-step code when the
/// account asks for it, and the add-a-device step when this device cannot
/// open the account keys yet.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  late final BrowserSignInController _browser;
  bool _browserWaiting = false;
  String? _tapNumber;
  Timer? _tapTimer;

  _SignInStage _stage = _SignInStage.form;
  List<String> _methods = const [];
  String _method = 'totp';
  int _backupsMoved = 0;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _browser = BrowserSignInController(
      account: ref.read(engineAccountProvider),
      transport: createBrowserSignInTransport(),
    );
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    unawaited(_browser.dispose());
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  /// Opens the provider's sign-in and waits for the answer. The sign-in
  /// continues like a password sign-in once the browser comes back.
  Future<void> _browserSignIn(String method) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _browserWaiting = true;
      _error = null;
    });
    try {
      await ref.read(vaultGateControllerProvider.notifier).ensureVault();
      final outcome = await _browser.start(method: method, email: _email.text);
      if (!mounted || outcome == null) return;
      final step = await settleBrowserSignIn(context, ref, outcome);
      if (!mounted || step == null) return;
      await finishBrowserSignInStep(context, ref, step);
    } on Object catch (error) {
      debugPrint('[SignInScreen] browser sign-in failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign you in. Try again.",
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _browserWaiting = false;
        });
      }
    }
  }

  Future<void> _signIn() async {
    if (_busy) return;
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final account = ref.read(engineAccountProvider);
    try {
      // The engine signs in only into an open vault, so a first run makes it.
      await ref.read(vaultGateControllerProvider.notifier).ensureVault();
      final step = await account.signIn(
        email: email,
        password: password,
        deviceName: accountDeviceName(account.platform),
      );
      _password.clear();
      if (step.mfaRequired) {
        if (!mounted) return;
        setState(() {
          _methods = step.methods;
          _method = step.methods.contains('totp')
              ? 'totp'
              : (step.methods.isEmpty ? 'totp' : step.methods.first);
          _code.clear();
          _stage = _SignInStage.code;
        });
        if (_method == 'email') await _sendEmailCode();
        return;
      }
      await _afterSignIn(step);
    } on Object catch (error) {
      debugPrint('[SignInScreen] sign-in failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign you in. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sends the email code for the second step. The engine sends at most one
  /// every 60 seconds.
  Future<void> _sendEmailCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(engineAccountProvider).signInEmailCode();
    } on Object catch (error) {
      debugPrint('[SignInScreen] email code failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't send the code. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The second step with a passkey. A cancelled prompt leaves the choices as
  /// they were.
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
      await _afterSignIn(step);
    } on Object catch (error) {
      debugPrint('[SignInScreen] passkey failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign you in with a passkey. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCode() async {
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
      await _afterSignIn(step);
    } on Object catch (error) {
      debugPrint('[SignInScreen] code failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't verify the code. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// This device gets the account keys now, or asks another device for them.
  Future<void> _afterSignIn(AccountSignInStep step) async {
    if (!step.bundleOpen) {
      final approved = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const AddDeviceScreen()),
      );
      if (!mounted) return;
      if (approved != true) {
        setState(() {
          _stage = _SignInStage.form;
          _error = "This device doesn't have your account keys yet.";
        });
        return;
      }
    }
    if (!mounted) return;
    if (step.backupsMoved > 0) {
      setState(() {
        _backupsMoved = step.backupsMoved;
        _stage = _SignInStage.moved;
      });
      return;
    }
    await completeAccountFlow(ref, Navigator.of(context));
  }

  /// Asks the other devices to approve, then polls until they answer. Stops at
  /// approval, denial or expiry.
  Future<void> _startTap() async {
    _tapTimer?.cancel();
    setState(() {
      _method = 'device';
      _tapNumber = null;
      _error = null;
      _busy = true;
    });
    try {
      final tap = await ref.read(engineAccountProvider).signInTapRequest();
      if (!mounted || _method != 'device') return;
      setState(() => _tapNumber = tap.number);
      _tapTimer = Timer.periodic(const Duration(seconds: 2), (_) => _pollTap());
    } on Object catch (error) {
      debugPrint('[SignInScreen] tap request failed: $error');
      if (!mounted) return;
      setState(() {
        _method = _fallbackMethod();
        _error = accountErrorText(
          error,
          fallback: "Couldn't ask your other device. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pollTap() async {
    if (_method != 'device' || _tapTimer == null) return;
    try {
      final status = await ref.read(engineAccountProvider).signInTapStatus();
      if (!mounted || _method != 'device') return;
      switch (status) {
        case 'approved':
          _stopTap();
          final step = await ref
              .read(engineAccountProvider)
              .signInTapApproved();
          await _afterSignIn(step);
        case 'denied':
          _stopTap(fallback: true);
          setState(
            () => _error = 'Your other device said this sign-in is not you.',
          );
        case 'expired':
          _stopTap(fallback: true);
          setState(() => _error = 'That sign-in request expired. Try again.');
      }
    } on Object catch (error) {
      debugPrint('[SignInScreen] tap status failed: $error');
      _stopTap(fallback: true);
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't check your other device. Try again.",
        );
      });
    }
  }

  void _stopTap({bool fallback = false}) {
    _tapTimer?.cancel();
    _tapTimer = null;
    if (!mounted) return;
    setState(() {
      _tapNumber = null;
      if (fallback) _method = _fallbackMethod();
    });
  }

  String _fallbackMethod() {
    for (final method in _methods) {
      if (method != 'device') return method;
    }
    return 'totp';
  }

  void _back() {
    if (_stage == _SignInStage.code) {
      _stopTap();
      setState(() {
        _stage = _SignInStage.form;
        _error = null;
      });
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _SignInStage.form => _buildForm(context),
      _SignInStage.code => _buildCode(context),
      _SignInStage.moved => _buildMoved(context),
    };
  }

  Widget _buildForm(BuildContext context) {
    return ToneGateScaffold(
      title: 'Sign in',
      subtitle: 'Sign in to your Syncter account.',
      onBack: _back,
      headerArt: null,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneField(
              fieldKey: SignInKeys.email,
              controller: _email,
              label: 'Email',
              hint: 'you@example.com',
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofocus: true,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            ToneField(
              fieldKey: SignInKeys.password,
              controller: _password,
              label: 'Password',
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _signIn(),
            ),
            const SizedBox(height: 12),
            ToneGateLink(
              key: SignInKeys.forgot,
              label: 'Forgot password?',
              alignEnd: true,
              bottomGap: 0,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ForgotPasswordScreen(),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ToneErrorNote(_error!, size: 13),
            ],
            const SizedBox(height: 24),
            ToneButton(
              key: SignInKeys.continueButton,
              label: 'Continue',
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : _signIn,
            ),
            BrowserSignInButtons(onPick: _browserSignIn),
            if (_browserWaiting) _browserWaitingRow(),
          ],
        ),
      ),
    );
  }

  /// Shown while the browser has the sign-in. Cancel forgets it in the
  /// engine; a refused answer that keeps it open shows its text here.
  Widget _browserWaitingRow() {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: ValueListenableBuilder<String?>(
        valueListenable: _browser.notice,
        builder: (context, notice, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Finish signing in in your browser.', style: context.toneBody),
            if (notice != null) ...[
              const SizedBox(height: 8),
              ToneErrorNote(notice, size: 13),
            ],
            ToneGateLink(
              label: 'Cancel',
              alignEnd: true,
              bottomGap: 0,
              onTap: () => unawaited(_browser.cancel()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCode(BuildContext context) {
    final byEmail = _method == 'email';
    final backupCode = _method == 'recovery_code';
    final byDevice = _method == 'device';
    return ToneGateScaffold(
      title: 'Two-step verification',
      subtitle: byDevice
          ? 'Approve this sign-in on your other device.'
          : byEmail
          ? 'Enter the code we emailed you.'
          : backupCode
          ? 'Enter one of your backup codes.'
          : 'Enter the 6-digit code from your authenticator app.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (byDevice) ...[
            if (_tapNumber != null)
              Text(
                _tapNumber!,
                key: SignInKeys.tapNumber,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 32,
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ToneErrorNote(_error!),
            ],
          ] else
            ToneField(
              fieldKey: SignInKeys.code,
              controller: _code,
              label: 'Code',
              keyboardType: backupCode
                  ? TextInputType.text
                  : TextInputType.number,
              inputFormatters: backupCode
                  ? null
                  : [FilteringTextInputFormatter.digitsOnly],
              maxLength: backupCode ? null : 6,
              autofocus: true,
              errorText: _error,
              onFieldSubmitted: (_) => _verifyCode(),
            ),
          if (!byDevice) ...[
            const SizedBox(height: 24),
            ToneButton(
              key: SignInKeys.verify,
              label: 'Verify',
              expand: true,
              loading: _busy,
              onPressed: _busy ? null : _verifyCode,
            ),
          ],
          const SizedBox(height: 16),
          if (_methods.contains('passkey') &&
              ref.watch(passkeyPlatformProvider).supported)
            ToneGateLink(
              key: SignInKeys.passkey,
              label: 'Use a passkey',
              alignEnd: true,
              bottomGap: 6,
              onTap: _busy ? null : () => unawaited(_usePasskey()),
            ),
          if (_methods.contains('device') && !byDevice)
            ToneGateLink(
              label: 'Approve on another device',
              alignEnd: true,
              bottomGap: 6,
              onTap: () => unawaited(_startTap()),
            ),
          if (_methods.contains('email') && _method != 'email')
            ToneGateLink(
              label: 'Use email code instead',
              alignEnd: true,
              bottomGap: 6,
              onTap: () {
                _stopTap();
                setState(() {
                  _method = 'email';
                  _code.clear();
                });
                unawaited(_sendEmailCode());
              },
            ),
          if (_methods.contains('recovery_code') && _method != 'recovery_code')
            ToneGateLink(
              label: 'Use a backup code',
              alignEnd: true,
              bottomGap: 0,
              onTap: () => setState(() {
                _stopTap();
                _method = 'recovery_code';
                _error = null;
                _code.clear();
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildMoved(BuildContext context) {
    final count = _backupsMoved;
    final text = count == 1
        ? 'Moved 1 backup into your account.'
        : 'Moved $count backups into your account.';
    return ToneGateScaffold(
      title: 'Signed in',
      subtitle: text,
      child: ToneButton(
        key: SignInKeys.movedContinue,
        label: 'Continue',
        expand: true,
        onPressed: () => completeAccountFlow(ref, Navigator.of(context)),
      ),
    );
  }
}
