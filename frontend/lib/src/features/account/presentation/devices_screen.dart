import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'sign_out_sheet.dart';

abstract final class DeviceKeys {
  static const list = ValueKey('account.devices.list');
  static const signOutThis = ValueKey('account.devices.sign-out-this');
  static const renameName = ValueKey('account.devices.rename-name');
  static const renameSave = ValueKey('account.devices.rename-save');
  static const confirm = ValueKey('account.devices.confirm');
}

/// The Devices page: every device signed in to the account, with rename and
/// sign-out. Both kinds of sign-out ask first.
class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  List<AccountDevice>? _devices;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  EngineAccount get _account => ref.read(engineAccountProvider);

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final devices = await _account.listDevices();
      if (!mounted) return;
      setState(() => _devices = devices);
    } on Object catch (error) {
      debugPrint('[DevicesScreen] list failed: $error');
      if (!mounted) return;
      setState(() {
        _error = accountErrorText(
          error,
          fallback: "Couldn't load your devices. Try again.",
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Runs one change, then reloads the list. Errors show above the list.
  Future<void> _change(Future<void> Function() action, String fallback) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
    } on Object catch (error) {
      debugPrint('[DevicesScreen] change failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = accountErrorText(error, fallback: fallback);
      });
    }
  }

  Future<void> _rename(AccountDevice device) async {
    final name = await showToneSheet<String>(
      context,
      title: 'Rename device',
      builder: (sheetContext) => _RenameForm(
        initial: device.name,
        onSave: (value) => Navigator.of(sheetContext).pop(value),
      ),
    );
    if (name == null || name == device.name) return;
    await _change(
      () => _account.renameDevice(device.id, name),
      "Couldn't rename this device. Try again.",
    );
  }

  Future<void> _signOutOther(AccountDevice device) async {
    final confirmed = await _confirmSheet(
      title: 'Sign out ${device.name}?',
      subtitle: "It's wiped the next time it connects.",
      rows: const [
        ('Access keys replaced', 'Old keys are removed from backups.'),
        ('Storage logins', 'Changed where the provider allows.'),
      ],
      commit: 'Sign out and wipe',
    );
    if (!confirmed) return;
    await _change(
      () => _account.signOutDevice(device.id),
      "Couldn't sign out that device. Try again.",
    );
  }

  /// The confirm sheet for a sign-out: the rows say what stops, and the danger
  /// button runs the change.
  Future<bool> _confirmSheet({
    required String title,
    required String subtitle,
    required List<(String, String)> rows,
    required String commit,
  }) async {
    final result = await showToneSheet<bool>(
      context,
      title: title,
      subtitle: subtitle,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneGroup(
            children: [
              for (final row in rows)
                ToneListRow(
                  title: row.$1,
                  subtitle: row.$2,
                  trailingChevron: false,
                ),
            ],
          ),
          const SizedBox(height: 16),
          ToneButton(
            key: DeviceKeys.confirm,
            label: commit,
            kind: ToneButtonKind.danger,
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          const SizedBox(height: 12),
          ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(false),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    return ToneGateScaffold(
      title: 'Devices',
      subtitle: 'Where your account is signed in.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (devices == null && _error != null)
            ToneGateRetry(message: _error!, onRetry: _load)
          else if (devices == null)
            const ToneProgressBar(indeterminate: true)
          else
            ToneGroup(
              children: [
                for (final device in devices)
                  ToneListRow(
                    key: ValueKey('account.devices.${device.id}'),
                    title: device.name,
                    subtitle: _subtitle(device),
                    trailingChevron: false,
                    trailing: device.current
                        ? null
                        : ToneRowAction(
                            label: 'Sign out',
                            onTap: _busy ? null : () => _signOutOther(device),
                          ),
                    onTap: _busy ? null : () => _rename(device),
                  ),
              ],
            ),
          const SizedBox(height: 12),
          Text(
            'Signing out wipes that device the next time it connects. Your backup access keys are replaced.',
            style: context.toneBody,
          ),
          if (devices != null && _error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 24),
          ToneButton(
            key: DeviceKeys.signOutThis,
            label: 'Sign out this device',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: _busy || devices == null
                ? null
                : () => showSignOutSheet(context),
          ),
        ],
      ),
    );
  }
}

String _subtitle(AccountDevice device) {
  final parts = <String>[
    if (device.current) 'This device',
    _activity(device.lastSeenAt),
    if (device.city.isNotEmpty) device.city,
  ];
  return parts.join(' · ');
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _activity(DateTime? seen) {
  if (seen == null) return '';
  final age = DateTime.now().difference(seen.toLocal());
  if (age.inMinutes < 5) return 'Active now';
  if (age.inMinutes < 60) return '${age.inMinutes} minutes ago';
  if (age.inHours < 24) return '${age.inHours} hours ago';
  final local = seen.toLocal();
  return '${local.day} ${_months[local.month - 1]}';
}

/// The rename sheet. It owns its controller and trims the name before saving.
class _RenameForm extends StatefulWidget {
  const _RenameForm({required this.initial, required this.onSave});

  final String initial;
  final ValueChanged<String> onSave;

  @override
  State<_RenameForm> createState() => _RenameFormState();
}

class _RenameFormState extends State<_RenameForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final value = _name.text.trim();
    if (value.isEmpty || value.length > 64) {
      setState(() => _error = 'Use 1 to 64 characters for the name.');
      return;
    }
    widget.onSave(value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: DeviceKeys.renameName,
          controller: _name,
          label: 'Name',
          autofocus: true,
          errorText: _error,
          onFieldSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 16),
        ToneButton(
          key: DeviceKeys.renameSave,
          label: 'Save',
          expand: true,
          onPressed: _save,
        ),
      ],
    );
  }
}
