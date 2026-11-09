import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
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
    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Cloud Recovery',
            subtitle: 'Recover with the email on your account.',
            onBack: () => Navigator.maybePop(context),
          ),
          const SizedBox(height: 28),
          switch (_step) {
            _RecoveryStep.email => _emailStep(),
            _RecoveryStep.otp => _otpStep(),
            _RecoveryStep.waiting => _waitingStep(),
            _RecoveryStep.password => _passwordStep(),
          },
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: context.quietBodySm.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _emailStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'We will email an 8-digit code. If Cloud Recovery is enabled, you '
          'can then wait for the recovery key to be released.',
          style: TextStyle(height: 1.45),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email'),
        ),
        const SizedBox(height: 20),
        QuietPrimaryButton(
          label: _busy ? 'Sending…' : 'Send code',
          onPressed: _busy ? null : _request,
        ),
      ],
    );
  }

  Widget _otpStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Enter the 8-digit code sent to ${_email.text.trim()}.',
          style: context.quietBodySm,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _otp,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: const InputDecoration(labelText: 'Code'),
        ),
        const SizedBox(height: 8),
        QuietPrimaryButton(
          label: _busy ? 'Verifying…' : 'Verify code',
          onPressed: _busy ? null : _verify,
        ),
        const SizedBox(height: 12),
        QuietLink(
          label: 'Use a different email',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Recovery requested',
          style: context.quietTitle.copyWith(fontSize: 18),
        ),
        const SizedBox(height: 8),
        Text(
          executeAfter == null
              ? 'We will wait for the configured period before releasing the key.'
              : 'The recovery key can be released after ${MaterialLocalizations.of(context).formatFullDate(executeAfter.toLocal())} '
                    '${TimeOfDay.fromDateTime(executeAfter.toLocal()).format(context)}.',
          style: context.quietBodySm,
        ),
        const SizedBox(height: 12),
        const Text(
          'Every signed-in device can cancel this request. If this wasn’t '
          'you, cancel now.',
          style: TextStyle(height: 1.45),
        ),
        const SizedBox(height: 20),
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
        QuietLink(label: 'Cancel recovery', onTap: _busy ? null : _cancel),
      ],
    );
  }

  Widget _passwordStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Choose a new account password. Your backups will be rewrapped '
          'with it.',
          style: TextStyle(height: 1.45),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _password,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'New account password'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirm,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Confirm password'),
        ),
        const SizedBox(height: 20),
        QuietPrimaryButton(
          label: _busy ? 'Recovering…' : 'Recover my backups',
          onPressed: _busy ? null : _complete,
        ),
      ],
    );
  }
}
