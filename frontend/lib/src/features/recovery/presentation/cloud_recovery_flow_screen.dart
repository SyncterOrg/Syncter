import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_code_input.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../account/presentation/gate_ui.dart';
import '../data/recovery_api.dart';
import '../data/recovery_providers.dart';

enum _RecoveryStep { email, otp, waiting, password }

class CloudRecoveryFlowScreen extends ConsumerStatefulWidget {
  const CloudRecoveryFlowScreen({super.key});

  @override
  ConsumerState<CloudRecoveryFlowScreen> createState() =>
      _CloudRecoveryFlowScreenState();
}

class _CloudRecoveryFlowScreenState
    extends ConsumerState<CloudRecoveryFlowScreen> {
  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  _RecoveryStep _step = _RecoveryStep.email;
  RecoveryIssued? _issued;
  RecoveryVerifyResult? _verified;
  RecoveryRequestStatus? _status;
  String? _error;
  bool _busy = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _deviceId;

  @override
  void initState() {
    super.initState();
    _deviceId = const Uuid().v4();
  }

  @override
  void dispose() {
    _email.dispose();
    _otp.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter the email on your account.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final issued = await ref.read(recoveryApiProvider).request(email);
      if (!mounted) return;
      setState(() {
        _issued = issued;
        _step = issued.requestId == null
            ? _RecoveryStep.email
            : _RecoveryStep.otp;
        if (issued.requestId == null) {
          _error = issued.message;
        }
      });
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final issued = _issued;
    if (issued?.requestId == null || issued?.requestToken == null) return;
    if (!RegExp(r'^\d{8}$').hasMatch(_otp.text.trim())) {
      setState(() => _error = 'Enter the 8-digit code from your email.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(recoveryApiProvider)
          .verifyOtp(
            requestId: issued!.requestId!,
            requestToken: issued.requestToken!,
            otp: _otp.text.trim(),
            deviceId: _deviceId!,
          );
      if (!mounted) return;
      setState(() {
        _verified = result;
        _step = _RecoveryStep.waiting;
      });
      await _refreshStatus();
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshStatus() async {
    final issued = _issued;
    if (issued?.requestId == null || issued?.requestToken == null) return;
    try {
      final status = await ref
          .read(recoveryApiProvider)
          .requestStatus(
            requestId: issued!.requestId!,
            requestToken: issued.requestToken!,
          );
      if (mounted) setState(() => _status = status);
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _cancel() async {
    final issued = _issued;
    if (issued?.requestId == null || issued?.requestToken == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(recoveryApiProvider)
          .cancel(
            requestId: issued!.requestId!,
            requestToken: issued.requestToken!,
          );
      if (mounted) Navigator.of(context).pop();
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _complete() async {
    final issued = _issued;
    if (issued?.requestId == null || issued?.requestToken == null) return;
    if (_password.text.length < 12) {
      setState(() => _error = 'Use at least 12 characters.');
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final recovered = await ref
          .read(recoveryApiProvider)
          .complete(
            requestId: issued!.requestId!,
            requestToken: issued.requestToken!,
          );
      await ref
          .read(vaultServiceProvider)
          .adoptRecoveredVault(
            record: recovered.record,
            vaultKey: recovered.vaultKey,
            newPassword: _password.text,
          );
      ref.read(vaultGateControllerProvider.notifier).refresh();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not install the recovery: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Cloud Recovery',
      subtitle: 'Recover with the email on your account.',
      onBack: () => Navigator.maybePop(context),
      art: ToneIllustrationSubject.recovery,
      headerArt: ToneIllustrationSubject.recovery,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          switch (_step) {
            _RecoveryStep.email => _emailStep(),
            _RecoveryStep.otp => _otpStep(),
            _RecoveryStep.waiting => _waitingStep(),
            _RecoveryStep.password => _passwordStep(),
          },
        ],
      ),
    );
  }

  Widget _errorLine() {
    final error = _error;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ToneErrorNote(error),
    );
  }

  Widget _emailStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneBody(
          'We will email an 8-digit code. If Cloud Recovery is enabled, you '
          'can then wait for the recovery key to be released.',
        ),
        const SizedBox(height: 16),
        ToneField(
          fieldKey: const ValueKey('recovery.flow.email'),
          controller: _email,
          label: 'Email',
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
        ),
        const SizedBox(height: 14),
        if (_error != null) ...[_errorLine()],
        if (_error == null) const SizedBox(height: 6),
        QuietPrimaryButton(
          label: 'Send code',
          busy: _busy,
          onPressed: _busy ? null : _request,
        ),
      ],
    );
  }

  Widget _otpStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneBody('Enter the 8-digit code sent to ${_email.text.trim()}.'),
        const SizedBox(height: 16),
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
        const SizedBox(height: 10),
        ToneCodeInput(
          key: const ValueKey('recovery.flow.code'),
          controller: _otp,
          length: 8,
          boxSize: 34,
          gap: 6,
          onChanged: (_) {},
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[_errorLine()],
        QuietPrimaryButton(
          label: 'Verify code',
          busy: _busy,
          onPressed: _busy ? null : _verify,
        ),
        const SizedBox(height: 12),
        ToneLink(
          fontWeight: FontWeight.w500,
          label: 'Use a different email',
          chevron: true,
          onTap: () {
            setState(() {
              _step = _RecoveryStep.email;
              _issued = null;
            });
          },
        ),
      ],
    );
  }

  Widget _waitingStep() {
    final canComplete = _status?.canComplete ?? false;
    final executeAfter = _verified?.executeAfter ?? _status?.executeAfter;
    final local = executeAfter?.toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Recovery requested',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 18,
            height: 24 / 18,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
            color: context.mono.ink,
          ),
        ),
        const SizedBox(height: 12),
        ToneBody(
          local == null
              ? 'We will wait for the configured period before releasing the key.'
              : 'The recovery key can be released after '
                    '${MaterialLocalizations.of(context).formatFullDate(local)} '
                    '${TimeOfDay.fromDateTime(local).format(context)}.',
        ),
        const SizedBox(height: 8),
        ToneBody(
          'Every signed-in device can cancel this request. If this wasn’t '
          'you, cancel now.',
          color: context.mono.ink,
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[_errorLine()],
        if (canComplete)
          QuietPrimaryButton(
            label: 'Set a new password',
            onPressed: () => setState(() => _step = _RecoveryStep.password),
          )
        else
          QuietPrimaryButton(
            label: 'Check again',
            onPressed: _busy ? null : _refreshStatus,
          ),
        const SizedBox(height: 12),
        ToneLink(
          fontWeight: FontWeight.w500,
          label: 'Cancel recovery',
          onTap: _busy ? null : _cancel,
        ),
      ],
    );
  }

  Widget _passwordStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneBody(
          'Choose a new Syncter password. Your backups will be rewrapped '
          'with it.',
        ),
        const SizedBox(height: 16),
        ToneField(
          fieldKey: const ValueKey('recovery.flow.password'),
          controller: _password,
          label: 'New Syncter password',
          enabled: !_busy,
          obscureText: _obscurePassword,
          autocorrect: false,
          trailing: ToneEyeButton(
            obscured: _obscurePassword,
            onPressed: () =>
                setState(() => _obscurePassword = !_obscurePassword),
          ),
        ),
        const SizedBox(height: 14),
        ToneField(
          fieldKey: const ValueKey('recovery.flow.confirm'),
          controller: _confirm,
          label: 'Confirm password',
          enabled: !_busy,
          obscureText: _obscureConfirm,
          autocorrect: false,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _complete(),
          trailing: ToneEyeButton(
            obscured: _obscureConfirm,
            onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
          ),
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[_errorLine()],
        QuietPrimaryButton(
          label: 'Recover my backups',
          busy: _busy,
          onPressed: _busy ? null : _complete,
        ),
      ],
    );
  }
}
