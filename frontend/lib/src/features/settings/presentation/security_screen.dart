import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/sync_client_service.dart';

abstract final class SecurityKeys {
  static const retry = ValueKey('settings.security.retry');
  static const totpSetup = ValueKey('settings.security.totp.setup');
  static const totpSecret = ValueKey('settings.security.totp.secret');
  static const totpCode = ValueKey('settings.security.totp.code');
  static const totpEnable = ValueKey('settings.security.totp.enable');
  static const totpCancel = ValueKey('settings.security.totp.cancel');
  static const emailMfaSend = ValueKey('settings.security.email-mfa.send');
  static const emailMfaCode = ValueKey('settings.security.email-mfa.code');
  static const emailMfaEnable = ValueKey('settings.security.email-mfa.enable');
  static const disable = ValueKey('settings.security.disable');
  static const disableCode = ValueKey('settings.security.disable.code');
  static const disableSubmit = ValueKey('settings.security.disable.submit');
  static const regenerate = ValueKey('settings.security.recovery.regenerate');
  static const recoveryCodes = ValueKey('settings.security.recovery.codes');
  static const recoveryCopy = ValueKey('settings.security.recovery.copy');
  static const recoveryDone = ValueKey('settings.security.recovery.done');
  static const emailVerifySend = ValueKey(
    'settings.security.email-verify.send',
  );
  static const emailVerifyCode = ValueKey(
    'settings.security.email-verify.code',
  );
  static const emailVerifySubmit = ValueKey(
    'settings.security.email-verify.submit',
  );
}

enum _SecurityForm { none, totpSetup, emailMfa, disableTotp, emailVerify }

/// Account sign-in security: two-step verification, recovery codes and email
/// verification.
///
/// TOTP secrets and recovery codes live only in this widget's memory. They are
/// never written to preferences or the database, and the secret is dropped as
/// soon as setup finishes or is cancelled.
class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});

  @override
  ConsumerState<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends ConsumerState<SecurityScreen> {
  final _totpCodeController = TextEditingController();
  final _emailMfaCodeController = TextEditingController();
  final _disableCodeController = TextEditingController();
  final _emailVerifyController = TextEditingController();

  MfaStatus? _status;
  bool _loading = true;
  String? _loadError;
  _SecurityForm _form = _SecurityForm.none;

  bool _totpStarting = false;
  bool _totpEnabling = false;
  TotpSetup? _totpSetup;
  bool _secretCopied = false;

  bool _emailMfaSending = false;
  bool _emailMfaEnabling = false;
  bool _emailMfaCodeSent = false;

  bool _disableBusy = false;

  bool _regenerating = false;
  List<String>? _recoveryCodes;
  bool _codesCopied = false;

  bool _emailVerifySending = false;
  bool _emailVerifyBusy = false;
  bool _emailVerifyCodeSent = false;
  bool? _emailVerified;

  String? _message;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStatus());
  }

  @override
  void dispose() {
    _totpCodeController.dispose();
    _emailMfaCodeController.dispose();
    _disableCodeController.dispose();
    _emailVerifyController.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final service = ref.read(syncClientServiceProvider);
      final status = await service.mfaStatus();
      bool? emailVerified;
      try {
        emailVerified = (await service.emailStatus()).verified;
      } on Object {
        // Older servers may not expose email status; keep the UI usable.
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _emailVerified = emailVerified ?? _emailVerified;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = authUserMessage(
          error,
          fallback: 'Account security could not be loaded. Please try again.',
        );
      });
    }
  }

  void _openForm(_SecurityForm form) {
    setState(() {
      _form = form;
      _error = null;
      _message = null;
    });
  }

  void _closeForm() {
    setState(() {
      _form = _SecurityForm.none;
      _emailMfaCodeSent = false;
      _emailVerifyCodeSent = false;
      _totpSetup = null;
      _totpCodeController.clear();
      _emailMfaCodeController.clear();
      _disableCodeController.clear();
      _emailVerifyController.clear();
    });
  }

  Future<void> _startTotpSetup() async {
    if (_totpStarting) return;
    setState(() {
      _form = _SecurityForm.totpSetup;
      _totpStarting = true;
      _totpSetup = null;
      _secretCopied = false;
      _error = null;
      _message = null;
      _totpCodeController.clear();
    });
    try {
      final setup = await ref.read(syncClientServiceProvider).startTotpSetup();
      if (!mounted) return;
      setState(() => _totpSetup = setup);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _form = _SecurityForm.none;
        _error = authUserMessage(
          error,
          fallback:
              'Authenticator setup could not be started. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _totpStarting = false);
    }
  }

  Future<void> _enableTotp() async {
    if (_totpEnabling) return;
    final code = _totpCodeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the 6-digit code from your app.');
      return;
    }
    setState(() {
      _totpEnabling = true;
      _error = null;
      _message = null;
    });
    try {
      final status = await ref.read(syncClientServiceProvider).enableTotp(code);
      if (!mounted) return;
      setState(() {
        _status = status;
        _form = _SecurityForm.none;
        _totpSetup = null;
        _totpCodeController.clear();
        _message =
            'Authenticator app is on. Save recovery codes before you sign out.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback:
              'The authenticator app could not be turned on. Try a new code.',
        );
      });
    } finally {
      if (mounted) setState(() => _totpEnabling = false);
    }
  }

  Future<void> _sendEmailMfaCode() async {
    if (_emailMfaSending) return;
    setState(() {
      _form = _SecurityForm.emailMfa;
      _emailMfaSending = true;
      _emailMfaCodeSent = false;
      _error = null;
      _message = null;
      _emailMfaCodeController.clear();
    });
    try {
      await ref.read(syncClientServiceProvider).sendMfaEmailCode();
      if (!mounted) return;
      setState(() {
        _emailMfaCodeSent = true;
        _message = 'A code is on its way. It can take a moment to arrive.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _form = _SecurityForm.none;
        _error = authUserMessage(
          error,
          fallback: 'The email code could not be sent. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _emailMfaSending = false);
    }
  }

  Future<void> _enableEmailMfa() async {
    if (_emailMfaEnabling) return;
    final code = _emailMfaCodeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code from the email.');
      return;
    }
    setState(() {
      _emailMfaEnabling = true;
      _error = null;
    });
    try {
      final status = await ref
          .read(syncClientServiceProvider)
          .enableEmailMfa(code);
      if (!mounted) return;
      setState(() {
        _status = status;
        _form = _SecurityForm.none;
        _emailMfaCodeSent = false;
        _emailMfaCodeController.clear();
        _message = 'Email two-factor is on.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'Email two-factor could not be turned on. Check the code.',
        );
      });
    } finally {
      if (mounted) setState(() => _emailMfaEnabling = false);
    }
  }

  Future<void> _disableEmailMfa() async {
    final controller = TextEditingController();
    try {
      await ref.read(syncClientServiceProvider).sendMfaEmailCode();
      if (!mounted) return;
      final code = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Turn off email two-factor'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: '8-digit email code'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Turn off'),
            ),
          ],
        ),
      );
      if (code == null || code.trim().isEmpty || !mounted) return;
      final status = await ref
          .read(syncClientServiceProvider)
          .disableEmailMfa(code.trim());
      if (!mounted) return;
      setState(() {
        _status = status;
        _message = 'Email two-factor is off.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'Email two-factor could not be turned off.',
        );
      });
    } finally {
      controller.dispose();
    }
  }

  Future<void> _disableTotp() async {
    if (_disableBusy) return;
    final code = _disableCodeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter a TOTP or recovery code to continue.');
      return;
    }
    setState(() {
      _disableBusy = true;
      _error = null;
      _message = null;
    });
    try {
      final status = await ref
          .read(syncClientServiceProvider)
          .disableTotp(code: code);
      if (!mounted) return;
      setState(() {
        _status = status;
        _form = _SecurityForm.none;
        _disableCodeController.clear();
        _message = status.enabled
            ? 'Authenticator app is off. Email two-factor remains on.'
            : 'Two-factor authentication is off.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'Two-factor authentication could not be turned off.',
        );
      });
    } finally {
      if (mounted) setState(() => _disableBusy = false);
    }
  }

  Future<void> _regenerateRecoveryCodes() async {
    if (_regenerating) return;
    setState(() {
      _regenerating = true;
      _form = _SecurityForm.none;
      _totpSetup = null;
      _error = null;
      _message = null;
      _codesCopied = false;
    });
    try {
      final result = await ref
          .read(syncClientServiceProvider)
          .regenerateRecoveryCodes();
      if (!mounted) return;
      setState(() {
        _recoveryCodes = result.recoveryCodes;
        _status = _status?.copyWith(recoveryCodesRemaining: result.count);
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback: 'Recovery codes could not be generated. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _regenerating = false);
    }
  }

  Future<void> _copyRecoveryCodes() async {
    final codes = _recoveryCodes;
    if (codes == null || codes.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: codes.join('\n')));
      if (!mounted) return;
      setState(() => _codesCopied = true);
    } on Object {
      if (!mounted) return;
      setState(
        () =>
            _error = 'Could not copy. Select the codes and copy them by hand.',
      );
    }
  }

  Future<void> _copySecret() async {
    final secret = _totpSetup?.secret;
    if (secret == null || secret.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: secret));
      if (!mounted) return;
      setState(() => _secretCopied = true);
    } on Object {
      if (!mounted) return;
      setState(
        () => _error = 'Could not copy. Select the key and copy it by hand.',
      );
    }
  }

  void _dismissRecoveryCodes() {
    setState(() {
      _recoveryCodes = null;
      _codesCopied = false;
    });
  }

  Future<void> _sendEmailVerification() async {
    if (_emailVerifySending) return;
    setState(() {
      _form = _SecurityForm.emailVerify;
      _emailVerifySending = true;
      _emailVerifyCodeSent = false;
      _error = null;
      _message = null;
      _emailVerifyController.clear();
    });
    try {
      final result = await ref
          .read(syncClientServiceProvider)
          .sendEmailVerification();
      if (!mounted) return;
      setState(() {
        if (result.alreadyVerified) {
          _emailVerified = true;
          _form = _SecurityForm.none;
          _message = 'Your email is already verified.';
        } else {
          _emailVerifyCodeSent = true;
          _message = 'A verification code is on its way.';
        }
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _form = _SecurityForm.none;
        _error = authUserMessage(
          error,
          fallback:
              'The verification email could not be sent. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _emailVerifySending = false);
    }
  }

  Future<void> _verifyEmail() async {
    if (_emailVerifyBusy) return;
    final code = _emailVerifyController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter the code from the email.');
      return;
    }
    setState(() {
      _emailVerifyBusy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(syncClientServiceProvider)
          .verifyEmail(code);
      if (!mounted) return;
      setState(() {
        _emailVerified = result.verified || result.alreadyVerified;
        _status = _status?.copyWith(emailVerified: true);
        _form = _SecurityForm.none;
        _emailVerifyCodeSent = false;
        _emailVerifyController.clear();
        _message = 'Email verified.';
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authUserMessage(
          error,
          fallback:
              'The email could not be verified. Check the code and try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _emailVerifyBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Account security',
            subtitle: 'Protect how you sign in to Syncter.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 36),
          if (_message != null || _error != null) ...[
            _buildFeedback(context),
            const SizedBox(height: 20),
          ],
          if (_loading) ..._buildLoading(context),
          if (!_loading && _loadError != null) ..._buildLoadError(context),
          if (!_loading && _loadError == null && _status != null) ...[
            ..._buildTwoFactorSection(context, _status!),
            const SizedBox(height: 40),
            ..._buildEmailVerificationSection(context),
          ],
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  List<Widget> _buildLoading(BuildContext context) {
    return [
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: 'Loading account security',
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildLoadError(BuildContext context) {
    return [
      Semantics(
        liveRegion: true,
        child: Text(
          _loadError!,
          style: context.quietBodySm.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ),
      const SizedBox(height: 8),
      QuietLink(
        key: SecurityKeys.retry,
        label: 'Try again',
        onTap: _loadStatus,
      ),
    ];
  }

  List<Widget> _buildTwoFactorSection(BuildContext context, MfaStatus status) {
    return [
      const QuietSectionLabel('Two-factor authentication'),
      QuietRow(
        title: 'Two-factor authentication',
        subtitle: _twoFactorSummary(status),
        trailingChevron: false,
      ),
      if (status.enabled)
        QuietRow(
          title: 'Recovery codes',
          subtitle:
              '${status.recoveryCodesRemaining} '
              '${status.recoveryCodesRemaining == 1 ? 'code' : 'codes'} remaining.',
          trailingChevron: false,
        ),
      const SizedBox(height: 10),
      if (!status.totpEnabled &&
          _form != _SecurityForm.totpSetup &&
          _recoveryCodes == null)
        QuietLink(
          key: SecurityKeys.totpSetup,
          label: _totpStarting
              ? 'Preparing authenticator setup…'
              : 'Set up authenticator app',
          onTap: _totpStarting ? null : _startTotpSetup,
        ),
      if (!status.emailEnabled &&
          _form != _SecurityForm.emailMfa &&
          _recoveryCodes == null)
        QuietLink(
          key: SecurityKeys.emailMfaSend,
          label: _emailMfaSending
              ? 'Sending email code…'
              : 'Set up email two-factor',
          onTap: _emailMfaSending ? null : _sendEmailMfaCode,
        ),
      if (status.totpEnabled &&
          _form != _SecurityForm.disableTotp &&
          _recoveryCodes == null)
        QuietLink(
          key: SecurityKeys.disable,
          label: status.emailEnabled
              ? 'Turn off authenticator app'
              : 'Turn off two-factor authentication',
          onTap: () => _openForm(_SecurityForm.disableTotp),
        ),
      if (status.emailEnabled && _form == _SecurityForm.none)
        QuietLink(label: 'Turn off email two-factor', onTap: _disableEmailMfa),
      if (_form == _SecurityForm.totpSetup) ...[
        const SizedBox(height: 20),
        ..._buildTotpSetup(context),
      ],
      if (_form == _SecurityForm.emailMfa) ...[
        const SizedBox(height: 20),
        ..._buildEmailMfaForm(context),
      ],
      if (_form == _SecurityForm.disableTotp) ...[
        const SizedBox(height: 20),
        ..._buildDisableForm(context, status),
      ],
      if (status.enabled) ...[
        const SizedBox(height: 32),
        const QuietSectionLabel('Recovery codes'),
        if (_recoveryCodes == null) ...[
          Text(
            'Recovery codes let you sign in if you lose your authenticator. '
            'Generating new codes replaces every old code.',
            style: context.quietBodySm,
          ),
          const SizedBox(height: 8),
          QuietLink(
            key: SecurityKeys.regenerate,
            label: _regenerating ? 'Generating codes…' : 'Generate new codes',
            onTap: _regenerating ? null : _regenerateRecoveryCodes,
          ),
        ] else
          ..._buildRecoveryCodes(context),
      ],
    ];
  }

  List<Widget> _buildTotpSetup(BuildContext context) {
    if (_totpStarting || _totpSetup == null) {
      return [
        Text('Creating a new authenticator key…', style: context.quietBodySm),
      ];
    }
    final setup = _totpSetup!;
    return [
      Text(
        'Add this key to your authenticator app, then enter the 6-digit code '
        'it shows. The key is shown once and is never saved on this device.',
        style: context.quietBodySm,
      ),
      const SizedBox(height: 14),
      Container(
        key: SecurityKeys.totpSecret,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          border: Border.all(color: context.quietHair),
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectionArea(
          child: Text(
            setup.secret,
            semanticsLabel: 'Authenticator setup key',
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 14,
              height: 1.6,
              letterSpacing: 1.0,
              color: context.quietInk,
            ),
          ),
        ),
      ),
      const SizedBox(height: 4),
      QuietLink(
        label: _secretCopied ? 'Key copied' : 'Copy key',
        onTap: _copySecret,
      ),
      if (setup.otpauthUrl.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Or add this link manually:', style: context.quietHint),
        const SizedBox(height: 4),
        SelectionArea(
          child: Text(
            setup.otpauthUrl,
            style: context.quietHint.copyWith(
              fontFamily: 'JetBrains Mono',
              fontSize: 11,
              height: 1.5,
            ),
          ),
        ),
      ],
      const SizedBox(height: 20),
      const QuietFieldLabel('6-digit code'),
      const SizedBox(height: 8),
      TextField(
        key: SecurityKeys.totpCode,
        controller: _totpCodeController,
        style: context.quietBody.copyWith(
          fontSize: 14,
          color: context.quietInk,
        ),
        decoration: const InputDecoration(hintText: '123456'),
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _enableTotp(),
      ),
      const SizedBox(height: 20),
      QuietPrimaryButton(
        key: SecurityKeys.totpEnable,
        label: 'Turn on authenticator app',
        busy: _totpEnabling,
        onPressed: _enableTotp,
      ),
      QuietLink(
        key: SecurityKeys.totpCancel,
        label: 'Cancel setup',
        onTap: _totpEnabling ? null : _closeForm,
      ),
    ];
  }

  List<Widget> _buildEmailMfaForm(BuildContext context) {
    return [
      Text(
        _emailMfaCodeSent
            ? 'Enter the code from the email to turn on email two-factor.'
            : 'Sending a code to your account email…',
        style: context.quietBodySm,
      ),
      if (_emailMfaCodeSent) ...[
        const SizedBox(height: 20),
        const QuietFieldLabel('Email code'),
        const SizedBox(height: 8),
        TextField(
          key: SecurityKeys.emailMfaCode,
          controller: _emailMfaCodeController,
          style: context.quietBody.copyWith(
            fontSize: 14,
            color: context.quietInk,
          ),
          decoration: const InputDecoration(hintText: '8-digit code'),
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _enableEmailMfa(),
        ),
        const SizedBox(height: 20),
        QuietPrimaryButton(
          key: SecurityKeys.emailMfaEnable,
          label: 'Turn on email two-factor',
          busy: _emailMfaEnabling,
          onPressed: _enableEmailMfa,
        ),
        QuietLink(
          label: _emailMfaSending ? 'Sending…' : 'Send another code',
          onTap: _emailMfaSending ? null : _sendEmailMfaCode,
        ),
      ],
      QuietLink(label: 'Cancel', onTap: _closeForm),
    ];
  }

  List<Widget> _buildDisableForm(BuildContext context, MfaStatus status) {
    final turnsOffAll = !status.emailEnabled;
    return [
      Text(
        'Enter a code from your authenticator app or one of your recovery '
        'codes to confirm.',
        style: context.quietBodySm,
      ),
      const SizedBox(height: 20),
      const QuietFieldLabel('Code'),
      const SizedBox(height: 8),
      TextField(
        key: SecurityKeys.disableCode,
        controller: _disableCodeController,
        style: context.quietBody.copyWith(
          fontSize: 14,
          color: context.quietInk,
        ),
        decoration: const InputDecoration(hintText: 'TOTP or recovery code'),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _disableTotp(),
      ),
      const SizedBox(height: 20),
      QuietPrimaryButton(
        key: SecurityKeys.disableSubmit,
        label: turnsOffAll
            ? 'Turn off two-factor authentication'
            : 'Turn off authenticator app',
        busy: _disableBusy,
        onPressed: _disableTotp,
      ),
      QuietLink(label: 'Cancel', onTap: _disableBusy ? null : _closeForm),
    ];
  }

  List<Widget> _buildRecoveryCodes(BuildContext context) {
    final codes = _recoveryCodes!;
    return [
      Semantics(
        liveRegion: true,
        child: Text(
          'Save these codes now. They replace all previous codes and are shown '
          'only once.',
          style: context.quietBodySm,
        ),
      ),
      const SizedBox(height: 14),
      Container(
        key: SecurityKeys.recoveryCodes,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          border: Border.all(color: context.quietHair),
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectionArea(
          child: Text(
            codes.join('\n'),
            semanticsLabel: 'New recovery codes',
            style: TextStyle(
              fontFamily: 'JetBrains Mono',
              fontSize: 14,
              height: 1.9,
              letterSpacing: 0.6,
              color: context.quietInk,
            ),
          ),
        ),
      ),
      const SizedBox(height: 4),
      QuietLink(
        key: SecurityKeys.recoveryCopy,
        label: _codesCopied ? 'Codes copied' : 'Copy codes',
        onTap: _copyRecoveryCodes,
      ),
      QuietLink(
        key: SecurityKeys.recoveryDone,
        label: "I've saved them",
        onTap: _dismissRecoveryCodes,
      ),
    ];
  }

  List<Widget> _buildEmailVerificationSection(BuildContext context) {
    final verified = _emailVerified ?? false;
    return [
      const QuietSectionLabel('Email verification'),
      QuietRow(
        title: 'Email verification',
        subtitle: _emailVerificationSummary(),
        trailingChevron: false,
      ),
      const SizedBox(height: 10),
      if (!verified &&
          _form != _SecurityForm.emailVerify &&
          _recoveryCodes == null)
        QuietLink(
          key: SecurityKeys.emailVerifySend,
          label: _emailVerifySending
              ? 'Sending verification code…'
              : 'Send verification code',
          onTap: _emailVerifySending ? null : _sendEmailVerification,
        ),
      if (!verified &&
          _form == _SecurityForm.emailVerify &&
          _recoveryCodes == null) ...[
        Text(
          _emailVerifyCodeSent
              ? 'Enter the code from the email to verify this address.'
              : 'Sending a verification code to your account email…',
          style: context.quietBodySm,
        ),
        if (_emailVerifyCodeSent) ...[
          const SizedBox(height: 20),
          const QuietFieldLabel('Verification code'),
          const SizedBox(height: 8),
          TextField(
            key: SecurityKeys.emailVerifyCode,
            controller: _emailVerifyController,
            style: context.quietBody.copyWith(
              fontSize: 14,
              color: context.quietInk,
            ),
            decoration: const InputDecoration(hintText: '8-digit code'),
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _verifyEmail(),
          ),
          const SizedBox(height: 20),
          QuietPrimaryButton(
            key: SecurityKeys.emailVerifySubmit,
            label: 'Verify email',
            busy: _emailVerifyBusy,
            onPressed: _verifyEmail,
          ),
        ],
        QuietLink(
          label: 'Cancel',
          onTap: _emailVerifySending ? null : _closeForm,
        ),
      ],
      const SizedBox(height: 8),
      Text(
        'Verifying your email confirms where account messages go. It does not '
        'change your vault password.',
        style: context.quietBodySm,
      ),
    ];
  }

  Widget _buildFeedback(BuildContext context) {
    if (_message == null && _error == null) return const SizedBox.shrink();
    final isError = _error != null;
    return Semantics(
      liveRegion: true,
      child: Text(
        isError ? _error! : _message!,
        style: context.quietBodySm.copyWith(
          color: isError ? Theme.of(context).colorScheme.error : null,
        ),
      ),
    );
  }

  String _twoFactorSummary(MfaStatus status) {
    if (!status.enabled) {
      return 'Off. Add an authenticator app or email code at sign-in.';
    }
    final methods = <String>[
      if (status.totpEnabled) 'authenticator app',
      if (status.emailEnabled) 'email code',
      if (status.recoveryCodesRemaining > 0) 'recovery codes',
    ];
    if (methods.isEmpty) return 'On.';
    return 'On. At sign-in: ${methods.join(', ')}.';
  }

  String _emailVerificationSummary() {
    final verified = _emailVerified;
    if (verified == true) return 'Verified.';
    if (verified == false) return 'Not verified.';
    return 'Not checked. Sending a code confirms it.';
  }
}
