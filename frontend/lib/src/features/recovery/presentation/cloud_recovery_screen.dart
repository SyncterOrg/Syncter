import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/login_screen.dart';
import '../data/recovery_api.dart';
import '../data/recovery_providers.dart';

class CloudRecoveryScreen extends ConsumerStatefulWidget {
  const CloudRecoveryScreen({super.key});

  @override
  ConsumerState<CloudRecoveryScreen> createState() =>
      _CloudRecoveryScreenState();
}

class _CloudRecoveryScreenState extends ConsumerState<CloudRecoveryScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _signedIn = false;
  bool _consent = false;
  int _delay = 24;
  RecoveryStatus? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = await ref.read(syncClientServiceProvider).getAuthToken();
    if (!mounted) return;
    if (token == null) {
      setState(() {
        _signedIn = false;
        _loading = false;
      });
      return;
    }
    setState(() {
      _signedIn = true;
      _loading = true;
      _error = null;
    });
    try {
      final status = await ref.read(recoveryApiProvider).status();
      if (!mounted) return;
      setState(() {
        _status = status;
        _delay = status.delayHours;
      });
    } on RecoveryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _enable() async {
    final vault = ref.read(vaultServiceProvider);
    final key = vault.vaultKeyBytes;
    if (key == null || vault.currentRecord == null) {
      setState(() => _error = 'Unlock your vault first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(recoveryApiProvider)
          .enroll(
            vaultKey: key,
            delayHours: _delay,
            record: vault.currentRecord,
          );
      await _load();
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disable() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(recoveryApiProvider).disable();
      await _load();
    } on RecoveryException catch (error) {
      if (mounted) setState(() => _error = error.message);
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
            subtitle: 'Optional provider-assisted recovery.',
            onBack: () => Navigator.maybePop(context),
          ),
          const SizedBox(height: 28),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (!_signedIn)
            QuietEmptyState(
              title: 'Sign in first',
              body: 'Cloud Recovery is tied to your account so another device can recover it.',
              action: QuietPrimaryButton(
                label: 'Sign in',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
                ),
              ),
            )
          else if (_status?.enrolled == true)
            _enrolled()
          else
            _enrollForm(),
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

  Widget _enrolled() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietRow(
          title: 'Cloud Recovery is on',
          subtitle:
              'Waiting period: ${_status?.delayHours ?? _delay} hours. '
              'Sign in and use “Forgot password” to start recovery.',
          leading: const QuietIcon('shield-check', size: 20),
        ),
        const SizedBox(height: 12),
        const Text(
          'Syncter can help restore access after email verification and the '
          'waiting period. This is provider-assisted recovery, not '
          'zero-knowledge.',
          style: TextStyle(height: 1.45),
        ),
        const SizedBox(height: 24),
        QuietLink(
          label: _busy ? 'Turning off…' : 'Turn off Cloud Recovery',
          onTap: _busy ? null : _disable,
        ),
      ],
    );
  }

  Widget _enrollForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'With Cloud Recovery on, Syncter can help you set a new password '
          'after you verify your email and wait. Your backups stay encrypted; '
          'this is provider-assisted recovery, not zero-knowledge.',
          style: TextStyle(height: 1.45),
        ),
        const SizedBox(height: 20),
        DropdownButtonFormField<int>(
          initialValue: _delay,
          decoration: const InputDecoration(labelText: 'Waiting period'),
          items: const [12, 24, 48, 72]
              .map(
                (hours) =>
                    DropdownMenuItem(value: hours, child: Text('$hours hours')),
              )
              .toList(),
          onChanged: (value) {
            if (value != null) setState(() => _delay = value);
          },
        ),
        const SizedBox(height: 12),
        InkWell(
          onTap: () => setState(() => _consent = !_consent),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: _consent,
                  onChanged: (value) =>
                      setState(() => _consent = value ?? false),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Text(
                    'I understand that Syncter can help recover my account, '
                    'and that this is provider-assisted recovery, not '
                    'zero-knowledge.',
                    style: TextStyle(height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        QuietPrimaryButton(
          label: _busy ? 'Enabling…' : 'Enable Cloud Recovery',
          onPressed: _consent && !_busy ? _enable : null,
        ),
      ],
    );
  }
}
