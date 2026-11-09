import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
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
  final _requestFormKey = GlobalKey<FormState>();
  final _resetFormKey = GlobalKey<FormState>();
  late final TextEditingController _emailController;
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  _ResetStep _step = _ResetStep.request;
  bool _busy = false;
  bool _obscurePassword = true;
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
    return QuietPage(
      maxWidth: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: _step == _ResetStep.done
                ? 'Password updated'
                : 'Reset sign-in password',
            subtitle: _step == _ResetStep.done
                ? null
                : 'We email a code to confirm it is you.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 28),
          if (_step == _ResetStep.request) ..._buildRequest(context),
          if (_step == _ResetStep.reset) ..._buildReset(context),
          if (_step == _ResetStep.done) ..._buildDone(context),
          const SizedBox(height: 24),
          Text(
            'This resets your Syncter sign-in password only. It does not change '
            'your vault password, and backups may still need the vault password '
            'or recovery code.',
            style: context.quietBodySm,
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  List<Widget> _buildRequest(BuildContext context) {
    return [
      Form(
        key: _requestFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QuietFieldLabel('Email'),
            const SizedBox(height: 8),
            TextFormField(
              key: PasswordResetKeys.email,
              controller: _emailController,
              style: context.quietBody.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: const InputDecoration(),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _requestCode(),
              validator: _validateEmail,
            ),
            const SizedBox(height: 24),
            QuietPrimaryButton(
              key: PasswordResetKeys.submit,
              label: 'Send reset code',
              busy: _busy,
              onPressed: _requestCode,
            ),
          ],
        ),
      ),
      if (_error != null) _ErrorText(_error!),
    ];
  }

  List<Widget> _buildReset(BuildContext context) {
    return [
      if (_message != null) ...[
        Semantics(
          liveRegion: true,
          child: Text(_message!, style: context.quietBodySm),
        ),
        const SizedBox(height: 20),
      ],
      Form(
        key: _resetFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QuietFieldLabel('Email'),
            const SizedBox(height: 8),
            TextFormField(
              key: PasswordResetKeys.email,
              controller: _emailController,
              style: context.quietBody.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: const InputDecoration(),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              validator: _validateEmail,
            ),
            const SizedBox(height: 20),
            const QuietFieldLabel('Reset code'),
            const SizedBox(height: 8),
            TextFormField(
              key: PasswordResetKeys.code,
              controller: _codeController,
              style: context.quietBody.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: const InputDecoration(hintText: 'From the email'),
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              textInputAction: TextInputAction.next,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the code from the email';
                }
                return null;
              },
            ),
            const SizedBox(height: 20),
            const QuietFieldLabel('New password'),
            const SizedBox(height: 8),
            TextFormField(
              key: PasswordResetKeys.password,
              controller: _passwordController,
              style: context.quietBody.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: InputDecoration(
                suffixIcon: IconButton(
                  tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.next,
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
            const SizedBox(height: 20),
            const QuietFieldLabel('Confirm new password'),
            const SizedBox(height: 8),
            TextFormField(
              key: PasswordResetKeys.confirm,
              controller: _confirmController,
              style: context.quietBody.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: const InputDecoration(),
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _resetPassword(),
              validator: (value) {
                if (value != _passwordController.text) {
                  return "Passwords don't match";
                }
                return null;
              },
            ),
            if (_error != null) _ErrorText(_error!, topPadding: 16),
            const SizedBox(height: 24),
            QuietPrimaryButton(
              key: PasswordResetKeys.submit,
              label: 'Reset password',
              busy: _busy,
              onPressed: _resetPassword,
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      QuietLink(label: 'Send a new code', onTap: _busy ? null : _requestCode),
    ];
  }

  List<Widget> _buildDone(BuildContext context) {
    return [
      if (_message != null) ...[
        Text(_message!, style: context.quietBody),
        const SizedBox(height: 20),
      ],
      QuietPrimaryButton(
        key: PasswordResetKeys.backToSignIn,
        label: 'Back to sign in',
        onPressed: _backToSignIn,
      ),
      if (_error != null) _ErrorText(_error!),
    ];
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message, {this.topPadding = 14});

  final String message;
  final double topPadding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: topPadding),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          style: context.quietBodySm.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ),
    );
  }
}
