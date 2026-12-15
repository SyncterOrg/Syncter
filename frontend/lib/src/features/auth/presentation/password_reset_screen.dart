import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/auth_controller.dart';
import '../data/sync_client_service.dart';

abstract final class PasswordResetKeys {
  static const email = ValueKey('auth.reset.email');
  static const code = ValueKey('auth.reset.code');
  static const password = ValueKey('auth.reset.password');
  static const confirm = ValueKey('auth.reset.confirm');
  static const submit = ValueKey('auth.reset.submit');
  static const backToSignIn = ValueKey('auth.reset.back-to-sign-in');
}

enum _ResetStep { request, reset, done }

/// Email-code reset for the Syncter *sign-in* password.
///
/// The vault password (and backup decryption) is separate and is never changed
/// by this screen.
class PasswordResetScreen extends ConsumerStatefulWidget {
  const PasswordResetScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  ConsumerState<PasswordResetScreen> createState() =>
      _PasswordResetScreenState();
}

class _PasswordResetScreenState extends ConsumerState<PasswordResetScreen> {
  static const _note =
      'This resets your Syncter sign-in password only. It does not change '
      'your vault password, and backups may still need the vault password '
      'or recovery code.';

  final _requestFormKey = GlobalKey<FormState>();
  final _resetFormKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  _ResetStep _step = _ResetStep.request;
  bool _busy = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _error;
  String? _message;

  @override
  void initState() {
    super.initState();
    _emailController = TextEditingController(text: widget.initialEmail.trim());
  }

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Enter your email';
    }
    if (!value.contains('@')) return 'Enter a valid email';
    return null;
  }

  Future<void> _requestCode() async {
    if (_busy) return;
    if (_requestFormKey.currentState != null) {
      if (!_requestFormKey.currentState!.validate()) return;
    } else if (_validateEmail(_emailController.text) != null) {
      setState(() => _error = 'Enter a valid email first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final result = await ref
          .read(syncClientServiceProvider)
          .requestPasswordReset(_emailController.text);
      if (!mounted) return;
      setState(() {
        _step = _ResetStep.reset;
        _message = result.message.isNotEmpty ? result.message : 'If an account exists for that email, a reset code has been sent.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'The reset code could not be requested. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resetPassword() async {
    if (_busy) return;
    if (!(_resetFormKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(syncClientServiceProvider)
          .resetPassword(
            email: _emailController.text,
            code: _codeController.text,
            password: _passwordController.text,
          );
      if (!mounted) return;
      setState(() {
        _step = _ResetStep.done;
        _message = result.message.isNotEmpty
            ? result.message
            : 'Password updated. Sign in with your new password.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback:
              'The password could not be reset. Check the code and try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _backToSignIn() {
    Navigator.of(context).pop(_emailController.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final art = switch (_step) {
      _ResetStep.request => ToneIllustrationSubject.signin,
      _ResetStep.reset => ToneIllustrationSubject.recovery,
      _ResetStep.done => ToneIllustrationSubject.done,
    };
    return ToneGateScaffold(
      title: _step == _ResetStep.done
          ? 'Password updated'
          : 'Reset sign-in password',
      subtitle: _step == _ResetStep.done
          ? null
          : 'We email a code to confirm it is you.',
      onBack: () => Navigator.of(context).maybePop(),
      art: art,
      headerArt: art,
      child: switch (_step) {
        _ResetStep.request => _buildRequest(context),
        _ResetStep.reset => _buildReset(context),
        _ResetStep.done => _buildDone(context),
      },
    );
  }

  Widget _buildRequest(BuildContext context) {
    return Form(
      key: _requestFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: PasswordResetKeys.email,
            controller: _emailController,
            label: 'Email',
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _requestCode(),
            validator: _validateEmail,
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            ToneErrorNote(_error!),
          ],
          const SizedBox(height: 24),
          QuietPrimaryButton(
            key: PasswordResetKeys.submit,
            label: 'Send reset code',
            busy: _busy,
            onPressed: _requestCode,
          ),
          const SizedBox(height: 14),
          const ToneBody(_note),
        ],
      ),
    );
  }

  Widget _buildReset(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_message != null) ...[
          Semantics(liveRegion: true, child: ToneBody(_message!)),
          const SizedBox(height: 16),
        ],
        Form(
          key: _resetFormKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ToneField(
                fieldKey: PasswordResetKeys.email,
                controller: _emailController,
                label: 'Email',
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                validator: _validateEmail,
              ),
              const SizedBox(height: 12),
              ToneField(
                fieldKey: PasswordResetKeys.code,
                controller: _codeController,
                label: 'Reset code',
                enabled: !_busy,
                hint: 'From the email',
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                autocorrect: false,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter the code from the email';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              ToneField(
                fieldKey: PasswordResetKeys.password,
                controller: _passwordController,
                label: 'New password',
                enabled: !_busy,
                obscureText: _obscurePassword,
                autocorrect: false,
                trailing: ToneEyeButton(
                  obscured: _obscurePassword,
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Enter a new password';
                  }
                  if (value.length < 8) {
                    return 'Use at least 8 characters';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              ToneField(
                fieldKey: PasswordResetKeys.confirm,
                controller: _confirmController,
                label: 'Confirm new password',
                enabled: !_busy,
                obscureText: _obscureConfirm,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _resetPassword(),
                trailing: ToneEyeButton(
                  obscured: _obscureConfirm,
                  onPressed: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                ),
                validator: (value) {
                  if (value != _passwordController.text) {
                    return "Passwords don't match";
                  }
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                ToneErrorNote(_error!),
              ],
              const SizedBox(height: 18),
              QuietPrimaryButton(
                key: PasswordResetKeys.submit,
                label: 'Reset password',
                busy: _busy,
                onPressed: _resetPassword,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ToneLink(
          fontWeight: FontWeight.w500,
          label: 'Send a new code',
          onTap: _busy ? null : _requestCode,
        ),
        const SizedBox(height: 4),
        const ToneBody(_note),
      ],
    );
  }

  Widget _buildDone(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_message != null) ...[
          Semantics(
            liveRegion: true,
            child: ToneBody(_message!, color: context.mono.ink),
          ),
          const SizedBox(height: 20),
        ],
        QuietPrimaryButton(
          key: PasswordResetKeys.backToSignIn,
          label: 'Back to sign in',
          onPressed: _backToSignIn,
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          ToneErrorNote(_error!),
        ],
        const SizedBox(height: 14),
        const ToneBody(_note),
      ],
    );
  }
}
