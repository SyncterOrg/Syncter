import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/platform_detection.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/browser_sign_in_controller.dart';
import '../data/browser_sign_in_transport.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'browser_sign_in_buttons.dart';
import 'browser_sign_in_continue.dart';
import 'forgot_password_screen.dart';
import 'gate_ui.dart';
import 'second_step_screen.dart';
import 'server_address_sheet.dart';
import 'sign_up_screen.dart';

abstract final class SignInKeys {
  static const email = ValueKey('account.sign-in.email');
  static const password = ValueKey('account.sign-in.password');
  static const continueButton = ValueKey('account.sign-in.continue');
  static const movedContinue = ValueKey('account.sign-in.moved-continue');
  static const forgot = ValueKey('account.sign-in.forgot');
  static const createAgain = ValueKey('account.sign-in.create-again');
}

enum _SignInStage { form, code, moved }

/// Sign in with the account email and password, the two-step code when the
/// account asks for it, and the add-a-device step when this device cannot
/// open the account keys yet.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key, this.email = '', this.sessionEnded = false});

  /// Filled in for a person who signs in again.
  final String email;

  /// The session on this device is over: say so above the fields.
  final bool sessionEnded;

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  late final BrowserSignInController _browser;
  bool _browserWaiting = false;

  _SignInStage _stage = _SignInStage.form;
  List<String> _methods = const [];
  int _backupsMoved = 0;
  String? _error;
  bool _busy = false;

  /// The server didn't know the account that this device has. It may have lost its
  /// data, so the account can be created again here.
  bool _unknownAccount = false;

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
      _unknownAccount = false;
    });
    final account = ref.read(engineAccountProvider);
    try {
      // The engine signs in only into an open vault, so a first run makes it.
      await ref.read(vaultGateControllerProvider.notifier).ensureVault();
      if (!mounted) return;
      final step = await account.signIn(
        email: email,
        password: password,
        deviceName: accountDeviceName(account.platform),
      );
      if (!mounted) return;
      _password.clear();
      if (step.mfaRequired) {
        setState(() {
          _methods = step.methods;
          _stage = _SignInStage.code;
        });
        return;
      }
      await _afterSignIn(step);
    } on Object catch (error) {
      debugPrint('[SignInScreen] sign-in failed: $error');
      if (!mounted) return;
      setState(() {
        _unknownAccount =
            widget.sessionEnded &&
            error is FfiException &&
            error.code == 'invalid_credentials';
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign you in. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A reset signs this device in too. The person can leave it before the keys
  /// are here, and this page would refuse a second sign-in.
  Future<void> _forgotPassword() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ForgotPasswordScreen()),
    );
    if (mounted) await endFlowWhenSignedIn(context, ref);
  }

  /// This device gets the account keys now, or asks another device for them.
  Future<void> _afterSignIn(AccountSignInStep step) async {
    if (!mounted) return;
    final opened = await openKeysAfterSignIn(context, ref, step);
    if (!mounted) return;
    if (opened != true) {
      setState(() {
        _stage = _SignInStage.form;
        _error = opened == null
            ? null
            : "This device doesn't have your account keys yet.";
      });
      return;
    }
    if (step.backupsMoved > 0) {
      setState(() {
        _backupsMoved = step.backupsMoved;
        _stage = _SignInStage.moved;
      });
      return;
    }
    await completeAccountFlow(ref, Navigator.of(context));
  }

  void _back() {
    if (_stage == _SignInStage.code) {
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
      _SignInStage.code => SecondStepScreen(
        methods: _methods,
        onSignedIn: _afterSignIn,
        onBack: _back,
      ),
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
            if (widget.sessionEnded) ...[
              const ToneBanner(
                role: ToneRole.amber,
                title: 'This session ended. Sign in again.',
              ),
              const SizedBox(height: 16),
            ],
            ToneField(
              fieldKey: SignInKeys.email,
              controller: _email,
              label: 'Email',
              hint: 'you@example.com',
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              // On a phone the keyboard would cover the logos, and Apple wants
              // its own seen at once.
              autofocus: widget.email.isEmpty && !isPhonePlatform(),
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            ToneField(
              fieldKey: SignInKeys.password,
              controller: _password,
              label: 'Password',
              autofocus: widget.email.isNotEmpty && !isPhonePlatform(),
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
              onTap: _forgotPassword,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              ToneErrorNote(_error!, size: 13),
            ],
            if (_unknownAccount) ...[
              const SizedBox(height: 12),
              ToneGateLink(
                key: SignInKeys.createAgain,
                label: 'Account gone from the server? Create it again',
                bottomGap: 0,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SignUpScreen(email: _email.text.trim()),
                  ),
                ),
              ),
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
            // A session that ended is on a server already.
            if (!widget.sessionEnded) ServerAddressLink(enabled: !_busy),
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
