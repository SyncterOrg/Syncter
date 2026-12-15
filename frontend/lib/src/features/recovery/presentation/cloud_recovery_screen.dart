import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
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

  static const _enrolBody =
      'With Cloud Recovery on, Syncter can help you set a new password after '
      'you verify your email and wait. Your backups stay encrypted; this is '
      'provider-assisted recovery, not zero-knowledge.';
  static const _consentBody =
      'I understand that Syncter can help recover my account, and that this is '
      'provider-assisted recovery, not zero-knowledge.';
  static const _enrolledBody =
      'Syncter can help restore access after email verification and the '
      'waiting period. This is provider-assisted recovery, not zero-knowledge.';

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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Cloud Recovery',
            subtitle: 'Optional provider-assisted recovery.',
            onBack: () => Navigator.maybePop(context),
          ),
          const SizedBox(height: 24),
          if (_loading)
            const ToneSkeleton(
              rows: 4,
              semanticsLabel: 'Loading Cloud Recovery',
            )
          else if (!_signedIn)
            ToneEmptyState(
              subject: ToneIllustrationSubject.signin,
              title: 'Sign in first',
              body: 'Cloud Recovery is tied to your account so another device can recover it.',
              actionLabel: 'Sign in',
              onAction: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
              ),
            )
          else if (_status?.enrolled == true)
            _enrolled(context)
          else
            _enrollForm(context),
        ],
      ),
    );
  }

  Widget _enrolled(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          ToneBanner(role: ToneRole.rose, icon: 'circle-alert', title: _error!),
          const SizedBox(height: 16),
        ],
        ToneGroup(
          children: [
            ToneListRow(
              title: 'Cloud Recovery is on',
              subtitle:
                  'Waiting period: ${_status?.delayHours ?? _delay} hours. '
                  'Sign in and use “Forgot password” to start recovery.',
              leading: const ToneRowGlyph('shield-check', role: ToneRole.green),
              trailingChevron: false,
              minHeight: 96,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(_enrolledBody, style: context.toneBody),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: ToneLink(
            color: ToneRole.device.accent(Theme.of(context).brightness),
            label: _busy ? 'Turning off…' : 'Turn off Cloud Recovery',
            onTap: _busy ? null : _disable,
          ),
        ),
        const SizedBox(height: 16),
        const Center(
          child: ToneIllustration(ToneIllustrationSubject.recovery, size: 240),
        ),
      ],
    );
  }

  Widget _enrollForm(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_enrolBody, style: context.toneBody),
        const SizedBox(height: 20),
        ToneSelectField<int>(
          label: 'Waiting period',
          value: _delay,
          options: [
            for (final hours in const [12, 24, 48, 72])
              ToneSelectOption(value: hours, label: '$hours hours'),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _delay = value);
          },
        ),
        const SizedBox(height: 12),
        ToneCheckboxRow(
          value: _consent,
          label: _consentBody,
          onChanged: (value) => setState(() => _consent = value),
        ),
        const SizedBox(height: 20),
        if (_error != null) ...[
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.error, size: 160),
          ),
          const SizedBox(height: 14),
          Text(
            _error!,
            style: context.toneBody.copyWith(
              color: ToneRole.rose.accent(brightness),
            ),
          ),
          const SizedBox(height: 14),
        ],
        ToneButton(
          label: _busy ? 'Enabling…' : 'Enable Cloud Recovery',
          loading: _busy,
          expand: true,
          onPressed: _consent && !_busy ? _enable : null,
        ),
      ],
    );
  }
}
