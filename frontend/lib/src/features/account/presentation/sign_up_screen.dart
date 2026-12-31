import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform_detection.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_password_strength.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/browser_sign_in_controller.dart';
import '../data/browser_sign_in_transport.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'browser_sign_in_buttons.dart';
import 'browser_sign_in_continue.dart';
import 'gate_ui.dart';
import 'recovery_key_screen.dart';
import 'server_address_sheet.dart';

abstract final class SignUpKeys {
  static const email = ValueKey('account.sign-up.email');
  static const password = ValueKey('account.sign-up.password');
  static const create = ValueKey('account.sign-up.create');
  static const code = ValueKey('account.sign-up.code');
  static const verify = ValueKey('account.sign-up.verify');
}

enum _SignUpStage { form, code, recoveryKey }

/// Create an account: email and password, the 6-digit email code, then the
/// account recovery key. The flow ends only after the person saves the key.
class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key, this.email = '', this.confirmEmail});

  /// Filled in for a person who creates an account again.
  final String email;

  /// The address of an account that is signed in here but not confirmed. The
  /// screen then starts at the email code.
  final String? confirmEmail;

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> {
  late final _email = TextEditingController(
    text: widget.confirmEmail ?? widget.email,
  );
  final _password = TextEditingController();
  final _code = TextEditingController();
  late final BrowserSignInController _browser;
  bool _browserWaiting = false;

  late _SignUpStage _stage = widget.confirmEmail == null
      ? _SignUpStage.form
      : _SignUpStage.code;
  String? _recoveryKey;
  String? _error;
  String? _notice;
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
    unawaited(_browser.dispose());
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  /// A social or company sign-up: the provider makes the account, so there is
  /// no password step. The sign-in then continues as on the sign-in screen.
  Future<void> _browserSignUp(String method) async {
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
      debugPrint('[SignUpScreen] browser sign-up failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't create your account. Try again.",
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

  Future<void> _create() async {
    if (_busy) return;
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty) {
      setState(() => _error = 'Enter your email.');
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
    final account = ref.read(engineAccountProvider);
    try {
      await ref.read(vaultGateControllerProvider.notifier).ensureVault();
      await account.signUp(
        email: email,
        password: password,
        deviceName: accountDeviceName(account.platform),
      );
      _password.clear();
      if (!mounted) return;
      setState(() {
        _notice = null;
        _code.clear();
        _stage = _SignUpStage.code;
      });
    } on Object catch (error) {
      debugPrint('[SignUpScreen] sign-up failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't create your account. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
      final key = await ref.read(engineAccountProvider).confirmEmail(code);
      if (!mounted) return;
      if (key == null) {
        await completeAccountFlow(ref, Navigator.of(context));
        return;
      }
      setState(() {
        _recoveryKey = key;
        _stage = _SignUpStage.recoveryKey;
      });
    } on Object catch (error) {
      debugPrint('[SignUpScreen] code failed: $error');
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

  Future<void> _resend() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final sent = await ref.read(engineAccountProvider).resendCode();
      if (!mounted) return;
      setState(() => _notice = sent ? 'A new code was sent.' : null);
    } on Object catch (error) {
      debugPrint('[SignUpScreen] resend failed: $error');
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

  void _back() {
    if (_stage == _SignUpStage.code && widget.confirmEmail == null) {
      setState(() {
        _stage = _SignUpStage.form;
        _error = null;
        _notice = null;
      });
      return;
    }
    Navigator.of(context).maybePop();
  }

  /// Shows the first letter and the domain, as the code screen does.
  String _maskedEmail() {
    final email = _email.text.trim();
    final at = email.indexOf('@');
    if (at <= 0) return email;
    return '${email[0]}••••${email.substring(at)}';
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _SignUpStage.form => _buildForm(),
      _SignUpStage.code => _buildCode(context),
      _SignUpStage.recoveryKey => RecoveryKeyScreen(
        recoveryKey: _recoveryKey!,
        allowBack: false,
        onContinue: () async {
          final navigator = Navigator.of(context);
          await ref.read(engineAccountProvider).confirmRecoveryKeySaved();
          await completeAccountFlow(ref, navigator);
        },
      ),
    };
  }

  Widget _buildForm() {
    return ToneGateScaffold(
      title: 'Create account',
      subtitle: 'Use an email and a password of at least 12 characters.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: SignUpKeys.email,
            controller: _email,
            label: 'Email',
            hint: 'you@example.com',
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            // On a phone the keyboard would cover the logos.
            autofocus: !isPhonePlatform(),
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: SignUpKeys.password,
            controller: _password,
            label: 'Password',
            hint: 'At least 12 characters',
            obscureText: true,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _create(),
          ),
          TonePasswordStrength(controller: _password),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: SignUpKeys.create,
            label: 'Create account',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _create,
          ),
          const SizedBox(height: 14),
          const TermsLine(),
          BrowserSignInButtons(onPick: _browserSignUp),
          if (_browserWaiting) _browserWaitingRow(),
          ServerAddressLink(enabled: !_busy),
        ],
      ),
    );
  }

  /// Shown while the browser has the sign-up. Cancel forgets it in the engine.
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
    return ToneGateScaffold(
      title: 'Check your email',
      subtitle: _email.text.trim().isEmpty
          ? 'Enter the 6-digit code we sent to your email.'
          : 'We sent a 6-digit code to ${_maskedEmail()}.',
      onBack: _back,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: SignUpKeys.code,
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
            key: SignUpKeys.verify,
            label: 'Verify',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _verify,
          ),
          if (_notice != null) ...[
            const SizedBox(height: 16),
            Text(_notice!, style: context.toneBody),
          ],
          const SizedBox(height: 16),
          ToneGateLink(
            label: 'Send a new code',
            alignEnd: true,
            bottomGap: 0,
            onTap: _busy ? null : _resend,
          ),
        ],
      ),
    );
  }
}
