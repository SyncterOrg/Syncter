import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/auth_controller.dart';
import '../data/sync_client_service.dart';

abstract final class MfaLoginKeys {
  static const code = ValueKey('auth.mfa.code');
  static const verify = ValueKey('auth.mfa.verify');
  static const sendEmail = ValueKey('auth.mfa.send-email');

  static ValueKey<String> method(String method) =>
      ValueKey('auth.mfa.method.$method');
}

/// Second step of a password login. Pops with `true` only after the server has
/// accepted a code and the session has been persisted by the auth controller.
class MfaLoginScreen extends ConsumerStatefulWidget {
  const MfaLoginScreen({super.key, required this.challenge});

  final MfaChallenge challenge;

  @override
  ConsumerState<MfaLoginScreen> createState() => _MfaLoginScreenState();
}

class _MfaLoginScreenState extends ConsumerState<MfaLoginScreen> {
  final _codeController = TextEditingController();
  late String _method;
  bool _busy = false;
  bool _sendingEmail = false;
  bool _emailSent = false;
  String? _error;
  String? _message;

  List<String> get _methods => widget.challenge.methods;

  @override
  void initState() {
    super.initState();
    _method = _methods.contains('totp')
        ? 'totp'
        : _methods.contains('email')
        ? 'email'
        : _methods.contains('recovery_code')
        ? 'recovery_code'
        : '';
    if (_method == 'email') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sendEmailCode();
      });
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  String _label(String method) {
    switch (method) {
      case 'totp':
        return 'Authenticator app';
      case 'email':
        return 'Email code';
      case 'recovery_code':
        return 'Recovery code';
      default:
        return method;
    }
  }

  String _hint() {
    switch (_method) {
      case 'totp':
        return 'Enter the 6-digit code from your authenticator app.';
      case 'email':
        return _emailSent
            ? 'Enter the 8-digit code sent to your email.'
            : 'Send a one-time code to your email, then enter it here.';
      case 'recovery_code':
        return 'Enter one of the recovery codes you saved when you set up two-step verification.';
      default:
        return '';
    }
  }

  Future<void> _selectMethod(String method) async {
    if (_busy || method == _method) return;
    setState(() {
      _method = method;
      _error = null;
      _message = null;
      _codeController.clear();
    });
    if (method == 'email' && !_emailSent) {
      await _sendEmailCode();
    }
  }

  Future<void> _sendEmailCode() async {
    if (_sendingEmail || _busy) return;
    setState(() {
      _sendingEmail = true;
      _error = null;
      _message = null;
    });
    try {
      await ref
          .read(syncClientServiceProvider)
          .sendMfaEmailCode(challengeToken: widget.challenge.challengeToken);
      if (!mounted) return;
      setState(() {
        _emailSent = true;
        _message =
            'A sign-in code is on its way. It can take a moment to arrive.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'The email code could not be sent. Try another method.',
        );
      });
    } finally {
      if (mounted) setState(() => _sendingEmail = false);
    }
  }

  Future<void> _verify() async {
    if (_busy) return;
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code to continue.');
      return;
    }
    if (_method.isEmpty) {
      setState(() => _error = 'No verification method is available.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .verifyLoginMfa(
            challengeToken: widget.challenge.challengeToken,
            code: code,
            method: _method,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'The code could not be verified. Check it and try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the auth controller alive while the code is being verified; this
    // screen is pushed from the login screen and may be the only listener.
    ref.watch(authControllerProvider);
    final canChangeMethod = _methods.length > 1;
    final expiryMinutes = (widget.challenge.expiresIn / 60).ceil();

    return ToneGateScaffold(
      title: 'Two-step verification',
      subtitle: expiryMinutes > 0
          ? 'Finish within $expiryMinutes ${expiryMinutes == 1 ? 'minute' : 'minutes'}.'
          : null,
      onBack: () => Navigator.of(context).pop(false),
      art: ToneIllustrationSubject.signin,
      headerArt: ToneIllustrationSubject.signin,
      child: _methods.isEmpty
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ToneErrorNote(
                  'This sign-in attempt has no available second factor. Go '
                  'back and sign in again.',
                ),
                const SizedBox(height: 20),
                ToneLink(
                  fontWeight: FontWeight.w500,
                  label: 'Back to sign in',
                  chevron: true,
                  onTap: () => Navigator.of(context).pop(false),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (canChangeMethod) ...[
                  const ToneSectionHeader('Verify with'),
                  const SizedBox(height: 8),
                  ToneGroupCard(
                    children: [
                      for (final method in _methods)
                        ToneChoiceRow(
                          key: MfaLoginKeys.method(method),
                          title: _label(method),
                          selected: _method == method,
                          onTap: () => _selectMethod(method),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
                ToneBody(_hint()),
                if (_method == 'email' && !_emailSent) ...[
                  const SizedBox(height: 10),
                  ToneLink(
                    fontWeight: FontWeight.w500,
                    key: MfaLoginKeys.sendEmail,
                    label: _sendingEmail
                        ? 'Sending code…'
                        : 'Send code to email',
                    onTap: _sendingEmail ? null : _sendEmailCode,
                  ),
                ],
                const SizedBox(height: 20),
                Text(
                  'Code',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 12.5,
                    height: 16 / 12.5,
                    fontWeight: FontWeight.w600,
                    color: context.mono.ink,
                  ),
                ),
                const SizedBox(height: 6),
                ToneField(
                  fieldKey: MfaLoginKeys.code,
                  controller: _codeController,
                  enabled: !_busy,
                  hint: switch (_method) {
                    'recovery_code' => 'XXXXX-XXXXX',
                    'email' => '8-digit code',
                    _ => '6-digit code',
                  },
                  keyboardType: _method == 'recovery_code'
                      ? TextInputType.text
                      : TextInputType.number,
                  textCapitalization: _method == 'recovery_code'
                      ? TextCapitalization.characters
                      : TextCapitalization.none,
                  autofillHints: _method == 'recovery_code'
                      ? null
                      : const [AutofillHints.oneTimeCode],
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onFieldSubmitted: (_) => _verify(),
                ),
                if (_message != null) ...[
                  const SizedBox(height: 14),
                  Semantics(liveRegion: true, child: ToneBody(_message!)),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  ToneErrorNote(_error!),
                ],
                SizedBox(height: _message == null && _error == null ? 26 : 12),
                QuietPrimaryButton(
                  key: MfaLoginKeys.verify,
                  label: 'Verify',
                  busy: _busy,
                  onPressed: _codeController.text.trim().isEmpty
                      ? null
                      : _verify,
                ),
                if (_method == 'email' && _emailSent) ...[
                  const SizedBox(height: 8),
                  ToneLink(
                    fontWeight: FontWeight.w500,
                    label: _sendingEmail
                        ? 'Sending code…'
                        : 'Send another code',
                    onTap: _sendingEmail ? null : _sendEmailCode,
                  ),
                ],
              ],
            ),
    );
  }
}
