import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_password_strength.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class AlertKeys {
  static const list = ValueKey('account.alerts.list');
  static const wasnt = ValueKey('account.alerts.wasnt-me');
  static const newPassword = ValueKey('account.alerts.new-password');
  static const confirm = ValueKey('account.alerts.confirm');
  static const confirmPassword = ValueKey('account.alerts.confirm-password');
}

/// The Alerts page: security events for this account, as the other devices
/// see them. Tapping an alert marks it read; a key handover alert offers "This
/// wasn't me".
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  List<AccountAlert>? _alerts;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final alerts = await _account.alertsList();
      if (!mounted) return;
      setState(() => _alerts = alerts);
    } on Object catch (error) {
      debugPrint('[AlertsScreen] list failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't load your alerts. Try again.",
        );
      });
    }
  }

  Future<void> _markRead(AccountAlert alert) async {
    try {
      await _account.alertsRead(ids: [alert.id]);
      if (!mounted) return;
      setState(() {
        _alerts = [
          for (final item in _alerts ?? const <AccountAlert>[])
            item.id == alert.id ? item.withRead() : item,
        ];
      });
    } on Object catch (error) {
      debugPrint('[AlertsScreen] mark read failed: $error');
    }
  }

  Future<void> _open(AccountAlert alert) async {
    // The sheet opens at once, so a second tap cannot open another one.
    if (!alert.read) unawaited(_markRead(alert));
    await showToneSheet<void>(
      context,
      title: alertTitle(alert.kind),
      subtitle: alertDetail(alert),
      builder: (sheetContext) => _AlertActions(
        alert: alert,
        onWasnt: () => _wasntMe(sheetContext, alert),
      ),
    );
  }

  Future<void> _wasntMe(BuildContext sheetContext, AccountAlert alert) async {
    Navigator.of(sheetContext).pop();
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _account.handoverNotMe(alert.refId);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const _NewPasswordScreen()),
      );
    } on Object catch (error) {
      debugPrint('[AlertsScreen] not-me failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't sign out that device. Try again.",
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final alerts = _alerts;
    return ToneGateScaffold(
      title: 'Alerts',
      subtitle: 'Security events for your account.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (alerts == null && _error == null)
            const ToneProgressBar(indeterminate: true)
          else if (alerts != null && alerts.isEmpty)
            Text('No alerts yet.', style: context.toneBody)
          else if (alerts != null)
            ToneGroup(
              children: [
                for (final alert in alerts)
                  ToneListRow(
                    key: ValueKey('account.alerts.${alert.id}'),
                    title: alertTitle(alert.kind),
                    subtitle: alertSummary(alert),
                    trailingChevron: false,
                    trailing: alert.read ? null : const _UnreadDot(),
                    onTap: () => _open(alert),
                  ),
              ],
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
        ],
      ),
    );
  }
}

extension on AccountAlert {
  AccountAlert withRead() => AccountAlert(
    id: id,
    kind: kind,
    deviceName: deviceName,
    city: city,
    refId: refId,
    createdAt: createdAt,
    read: true,
  );
}

class _UnreadDot extends StatelessWidget {
  const _UnreadDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: context.mono.ink,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// The actions under an alert. "This wasn't me" shows only on a key handover
/// alert.
class _AlertActions extends StatelessWidget {
  const _AlertActions({required this.alert, required this.onWasnt});

  final AccountAlert alert;
  final VoidCallback onWasnt;

  @override
  Widget build(BuildContext context) {
    if (alert.kind != 'keys_handed_over') {
      return const SizedBox.shrink();
    }
    return ToneButton(
      key: AlertKeys.wasnt,
      label: "This wasn't me",
      kind: ToneButtonKind.secondary,
      expand: true,
      onPressed: onWasnt,
    );
  }
}

/// Sets a new password on the device that answered "This wasn't me". The
/// one-time grant from the engine makes this possible without the old
/// password.
class _NewPasswordScreen extends ConsumerStatefulWidget {
  const _NewPasswordScreen();

  @override
  ConsumerState<_NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends ConsumerState<_NewPasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final value = _password.text;
    if (!accountPasswordLongEnough(value)) {
      setState(() => _error = 'Use at least 12 characters for your password.');
      return;
    }
    if (value != _confirm.text) {
      setState(() => _error = "The passwords don't match.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(engineAccountProvider).setPasswordAfterNotMe(value);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on Object catch (error) {
      debugPrint('[NewPasswordScreen] save failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(
          error,
          fallback: "Couldn't save the password. Try again.",
        );
      });
    }
  }

  /// Until a new password is set, whoever reset the old one can sign in again.
  Future<void> _leave() async {
    if (_busy) return;
    final leave = await showReviewSheet(
      context,
      title: 'Leave without a new password?',
      subtitle: 'Your old password still works for the other person.',
      rows: const [],
      commitLabel: 'Leave',
      cancelLabel: 'Set a new password',
      danger: true,
    );
    if (leave && mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: _form(context),
    );
  }

  Widget _form(BuildContext context) {
    return ToneGateScaffold(
      title: 'Set a new password',
      subtitle: 'The device that received your keys is signed out. Set a new password.',
      onBack: () => Navigator.of(context).maybePop(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            fieldKey: AlertKeys.newPassword,
            controller: _password,
            label: 'New password',
            hint: 'At least 12 characters',
            obscureText: true,
            autofocus: true,
            textInputAction: TextInputAction.next,
          ),
          TonePasswordStrength(controller: _password),
          const SizedBox(height: 16),
          ToneField(
            fieldKey: AlertKeys.confirmPassword,
            controller: _confirm,
            label: 'Confirm new password',
            obscureText: true,
            errorText: _error,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AlertKeys.confirm,
            label: 'Set new password',
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : _save,
          ),
        ],
      ),
    );
  }
}

/// The alert's title in the app's words. Unknown kinds get a neutral title.
String alertTitle(String kind) {
  return switch (kind) {
    'new_device_sign_in' => 'New device signed in',
    'password_changed' => 'Password changed',
    'keys_handed_over' => 'Your password was reset',
    'keys_started_over' => 'New keys were made',
    'recovery_started' => 'Recovery started',
    'recovery_cancelled' => 'Recovery cancelled',
    'recovery_finished' => 'Recovery finished',
    'two_factor_changed' => '2FA changed',
    'backup_key_exported' => 'Backup key exported',
    'failed_sign_ins' => '5 failed sign-ins',
    'new_share' => 'New share',
    'earlier_devices_signed_out' => 'Earlier devices were signed out',
    'company_sign_in_changed' => 'Company sign-in changed',
    _ => 'Security event',
  };
}

String alertSummary(AccountAlert alert) {
  return switch (alert.kind) {
    'keys_handed_over' => 'A ${_device(alert)} received your keys.',
    'new_device_sign_in' => 'A ${_device(alert)} signed in.',
    'failed_sign_ins' => 'Check your account if this wasn\'t you',
    'earlier_devices_signed_out' => 'Sign in there again to use your account',
    _ => _device(alert, fallback: ''),
  };
}

String alertDetail(AccountAlert alert) {
  return switch (alert.kind) {
    'keys_handed_over' =>
      'A ${_device(alert)} received your keys. If this wasn\'t you, tap "This wasn\'t me".',
    'failed_sign_ins' => "Check your account if this wasn't you.",
    'earlier_devices_signed_out' => "Your email address was confirmed for the first time, so devices that signed in before were signed out. Their backups stay on them. Sign in there again to use your account. If this wasn't you, reset your password.",
    'company_sign_in_changed' => "The sign-in of your workspace was set up, changed or turned off. If this wasn't you, sign out devices you don't know, change your password and check the company sign-in settings.",
    _ => alertSummary(alert),
  };
}

String _device(AccountAlert alert, {String fallback = 'device'}) {
  final name = alert.deviceName.trim();
  final city = alert.city.trim();
  if (name.isEmpty) return fallback;
  return city.isEmpty ? name : '$name · $city';
}
