import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_password_strength.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'add_device_screen.dart';
import 'browser_sign_in_continue.dart';
import 'gate_ui.dart';
import 'second_step_screen.dart';

abstract final class ForgotPasswordKeys {
  static const email = ValueKey('account.forgot.email');
  static const code = ValueKey('account.forgot.code');
  static const password = ValueKey('account.forgot.password');
  static const reset = ValueKey('account.forgot.reset');
  static const mfaCode = ValueKey('account.forgot.mfa-code');
  static const verify = ValueKey('account.forgot.verify');
}

/// `mfa` is the second factor the reset asks for. `secondStep` is the one of the
/// sign-in that follows it.
enum _ForgotStage { form, mfa, secondStep, waiting }

/// Forgot password: an email code and a new password, then sign-in on this
/// device. The other devices hand over the keys by themselves; when none does,
/// the add-a-device options open the keys.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({
    super.key,
    this.pollEvery = const Duration(seconds: 5),
  });

  /// How often the wait for the keys checks again.
  final Duration pollEvery;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _mfa = TextEditingController();

  _ForgotStage _stage = _ForgotStage.form;
  String _mfaMethod = 'totp';
  List<String> _signInMethods = const [];

  /// What the server has already accepted a reset for. Its code is used up, so
  /// trying again only signs in.
  (String, String)? _resetDone;
  String? _error;
  String? _notice;
  bool _busy = false;
  bool _checking = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _mfa.dispose();
    super.dispose();
  }

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _sendCode() async {
    if (_busy) return;
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Enter your email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _account.requestPasswordReset(email);
      if (!mounted) return;
      setState(() => _notice = 'A new code was sent.');
    } on Object catch (error) {
      debugPrint('[ForgotPasswordScreen] send failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't send a new code. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    if (_busy) return;
    final email = _email.text.trim();
    final code = _code.text.trim();
    final password = _password.text;
    if (email.isEmpty) {
      setState(() => _error = 'Enter your email.');
      return;
    }
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    if (!accountPasswordLongEnough(password)) {
      setState(() => _error = 'Use at least 12 characters for your password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _resetAndSignIn();
    } on Object catch (error) {
      if (!mounted) return;
      if (error is FfiException && error.code == 'mfa_required') {
        setState(() {
          _mfaMethod = 'totp';
          _stage = _ForgotStage.mfa;
          _mfa.clear();
        });
        return;
      }
      debugPrint('[ForgotPasswordScreen] reset failed: $error');
      _showError(error, "Couldn't finish that. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _resetIsDone =>
      _resetDone == (_email.text.trim(), _password.text) && _resetDone != null;

  /// Sets the new password once, then signs this device in with it.
  Future<void> _resetAndSignIn({String? mfaMethod, String? mfaCode}) async {
    if (!_resetIsDone) {
      final email = _email.text.trim();
      final password = _password.text;
      await _account.resetPassword(
        email: email,
        code: _code.text.trim(),
        password: password,
        mfaMethod: mfaMethod,
        mfaCode: mfaCode,
      );
      _resetDone = (email, password);
    }
    if (!mounted) return;
    await _signIn();
  }

  /// Shows a failure. Once the new password is set the form comes back and says
  /// so, because only the sign-in is left to do.
  void _showError(Object error, String fallback) {
    final text = accountErrorText(error, fallback: fallback);
    setState(() {
      _error = _resetIsDone ? 'Your new password is set. $text' : text;
      if (_resetIsDone) _stage = _ForgotStage.form;
    });
  }

  /// "Use email code instead": the reset goes out again with the email as the
  /// second step. The code already typed is that step, so no second email goes
  /// out.
  Future<void> _useEmailCode() async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await _resetAndSignIn(mfaMethod: 'email');
    } on Object catch (error) {
      debugPrint('[ForgotPasswordScreen] email second step failed: $error');
      if (!mounted) return;
      _showError(error, "Couldn't finish that. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyMfa() async {
    if (_busy) return;
    final code = _mfa.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _resetAndSignIn(mfaMethod: _mfaMethod, mfaCode: code);
    } on Object catch (error) {
      debugPrint('[ForgotPasswordScreen] code failed: $error');
      if (!mounted) return;
      _showError(error, "Couldn't verify the code. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Signs this device in with the new password. The keys come by handover
  /// when another device is signed in.
  Future<void> _signIn() async {
    // The engine signs in only into an open vault, so a first run makes it.
    await ref.read(vaultGateControllerProvider.notifier).ensureVault();
    if (!mounted) return;
    final account = _account;
    final step = await account.signIn(
      email: _email.text.trim(),
      password: _password.text,
      deviceName: accountDeviceName(account.platform),
    );
    if (step.mfaRequired) {
      if (!mounted) return;
      setState(() {
        _signInMethods = step.methods;
        _stage = _ForgotStage.secondStep;
      });
      return;
    }
    await _afterSignIn(step);
  }

  Future<void> _afterSignIn(AccountSignInStep step) async {
    if (!mounted) return;
    _password.clear();
    if (step.bundleOpen || step.recoveryKey != null) {
      final opened = await openKeysAfterSignIn(context, ref, step);
      if (opened != true || !mounted) return;
      await completeAccountFlow(ref, Navigator.of(context));
      return;
    }
    setState(() => _stage = _ForgotStage.waiting);
    _timer?.cancel();
    _timer = Timer.periodic(widget.pollEvery, (_) => _checkKeys());
    unawaited(_checkKeys());
  }

  /// Runs the account pass and reads whether the keys arrived.
  Future<void> _checkKeys() async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      final account = _account;
      await account.pass();
      final status = await account.status();
      if (!mounted) return;
      if (status.bundleOpen) {
        _timer?.cancel();
        await completeAccountFlow(ref, Navigator.of(context));
      }
    } on Object catch (error) {
      // A failed check keeps the wait going; the next check retries.
      debugPrint('[ForgotPasswordScreen] key check failed: $error');
    } finally {
      _checking = false;
    }
  }

  Future<void> _useAnotherWay() async {
    _timer?.cancel();
    final opened = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const AddDeviceScreen()),
    );
    if (!mounted) return;
    if (opened == true) {
      await completeAccountFlow(ref, Navigator.of(context));
      return;
    }
    setState(() => _error = "This device doesn't have your account keys yet.");
    _timer = Timer.periodic(widget.pollEvery, (_) => _checkKeys());
  }

  void _back() {
    if (_stage == _ForgotStage.mfa || _stage == _ForgotStage.secondStep) {
      setState(() {
        _stage = _ForgotStage.form;
        _error = null;
      });
      return;
    }
    if (_stage == _ForgotStage.waiting) {
      _timer?.cancel();
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _ForgotStage.form => _buildForm(),
      _ForgotStage.mfa => _buildMfa(),
      _ForgotStage.secondStep => SecondStepScreen(
        methods: _signInMethods,
        onSignedIn: _afterSignIn,
        onBack: _back,
      ),
      _ForgotStage.waiting => _buildWaiting(),
    };
  }

  Widget _buildForm() {
    return ToneGateScaffold(
      title: 'Forgot password',
      subtitle: 'We email a code to confirm it is you.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: ForgotPasswordKeys.email,
            controller: _email,
            label: 'Email',
            hint: 'you@example.com',
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            autofocus: true,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: ForgotPasswordKeys.code,
            controller: _code,
            label: 'Reset code',
            hint: 'From the email',
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: ForgotPasswordKeys.password,
            controller: _password,
            label: 'New password',
            hint: 'At least 12 characters',
            obscureText: true,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _reset(),
          ),
          TonePasswordStrength(controller: _password),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, style: context.toneBody),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: ForgotPasswordKeys.reset,
            label: _resetIsDone ? 'Sign in' : 'Reset password',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _reset,
          ),
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Send a new code',
            alignEnd: true,
            bottomGap: 0,
            onTap: _busy ? null : _sendCode,
          ),
        ],
      ),
    );
  }

  Widget _buildMfa() {
    final backupCode = _mfaMethod == 'recovery_code';
    return ToneGateScaffold(
      title: 'Two-step verification',
      subtitle: backupCode
          ? 'Enter one of your backup codes.'
          : 'Enter the 6-digit code from your authenticator app.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            key: ValueKey('account.forgot.mfa.$_mfaMethod'),
            fieldKey: ForgotPasswordKeys.mfaCode,
            controller: _mfa,
            label: 'Code',
            keyboardType: backupCode
                ? TextInputType.text
                : TextInputType.number,
            inputFormatters: backupCode
                ? null
                : [FilteringTextInputFormatter.digitsOnly],
            maxLength: secondStepCodeLength(_mfaMethod),
            autofocus: true,
            errorText: _error,
            onFieldSubmitted: (_) => _verifyMfa(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: ForgotPasswordKeys.verify,
            label: 'Verify',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _verifyMfa,
          ),
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Use email code instead',
            alignEnd: true,
            bottomGap: 6,
            onTap: _busy ? null : () => unawaited(_useEmailCode()),
          ),
          ToneGateLink(
            label: backupCode
                ? 'Use your authenticator app'
                : 'Use a backup code',
            alignEnd: true,
            bottomGap: 0,
            onTap: _busy
                ? null
                : () => setState(() {
                    _mfaMethod = backupCode ? 'totp' : 'recovery_code';
                    _error = null;
                    _mfa.clear();
                  }),
          ),
        ],
      ),
    );
  }

  Widget _buildWaiting() {
    return ToneGateScaffold(
      title: 'Getting your keys',
      subtitle: 'Your other devices hand over the keys automatically.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ToneProgressBar(indeterminate: true),
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneGateLink(
            label: 'Use another way',
            alignEnd: true,
            bottomGap: 0,
            onTap: _useAnotherWay,
          ),
        ],
      ),
    );
  }
}
