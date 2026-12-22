import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/drive_controller.dart';
import '../domain/drive_desktop.dart';
import '../domain/drive_models.dart';

/// Settings → Drive. Renders nothing on web and phones.
class DriveSettingsSection extends ConsumerWidget {
  const DriveSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final desktop = ref.watch(driveDesktopProvider);
    if (desktop == DriveDesktop.none) return const SizedBox.shrink();

    return ref
        .watch(driveControllerProvider)
        .when(
          data: (state) => _DriveBody(state: state, desktop: desktop),
          loading: () => const SizedBox(
            height: 64,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => ToneBanner(
            role: ToneRole.rose,
            title: error is DriveException
                ? driveErrorMessage(error.code)
                : driveErrorMessage(''),
          ),
        );
  }
}

class _DriveBody extends ConsumerWidget {
  const _DriveBody({required this.state, required this.desktop});

  final DriveState state;
  final DriveDesktop desktop;

  static const _linuxPasswordCaption =
      "This address contains the drive's password. Anyone who has it can "
      'open the drive until you turn it off.';

  static const _topRows = <(String, String, String)>[
    ('Connections', 'Your storage connections', 'folder'),
    ('Sync pairs', 'Your folder pairs', 'arrow-left-right'),
    (
      'Backups',
      'Read-only. One dated folder per snapshot, plus Latest.',
      'lock',
    ),
  ];

  String? get _openLabel => switch (desktop) {
    DriveDesktop.macos => 'Open in Finder',
    DriveDesktop.windows => 'Open in Explorer',
    DriveDesktop.gnome || DriveDesktop.kde => 'Open in file manager',
    _ => null,
  };

  /// What the drive does now. "On" alone is only the saved setting.
  String get _statusLine {
    final status = state.status;
    if (!status.enabled) {
      return 'Off. Turn on to open Syncter places in Finder or Explorer.';
    }
    if (status.serving) return 'On. Stays up while Syncter runs.';
    if ((status.lastError ?? '').isNotEmpty) {
      return "On, but it couldn't start. Turn it off and on again.";
    }
    return 'On, but not running in this app yet.';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(driveControllerProvider.notifier);
    final status = state.status;
    final on = status.enabled;
    final address = status.address;
    final busy = state.busy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error != null)
          ToneBanner(role: ToneRole.rose, title: state.error!),
        if (desktop == DriveDesktop.windows) ...[
          _limitNotice(controller),
          const SizedBox(height: 24),
        ],
        ToneGroup(
          label: 'Network drive',
          children: [
            ToneListRow(
              title: 'Show Syncter as a drive',
              subtitle: _statusLine,
              trailingChevron: false,
              minHeight: 64,
              toggled: on,
              trailing: ToneToggle(value: on, visualOnly: true),
              onTap: busy ? null : () => controller.setEnabled(!on),
            ),
            if (on)
              ToneListRow(
                title: 'Drive name',
                value: status.name,
                trailingChevron: true,
                minHeight: 64,
                onTap: busy ? null : () => _rename(context, controller),
              ),
          ],
        ),
        if (on && status.unreadableCount > 0) ...[
          const SizedBox(height: 12),
          Text(
            status.unreadableCount == 1
                ? "1 backup version can't be read, so the drive doesn't show "
                      'it.'
                : "${status.unreadableCount} backup versions can't be read, so "
                      "the drive doesn't show them.",
            style: context.toneBody,
          ),
        ],
        if (on && address != null) ...[
          const SizedBox(height: 24),
          ToneGroup(
            label: 'Address',
            children: [
              ToneListRow(
                title: 'Address',
                subtitle: address,
                trailingChevron: false,
                minHeight: 64,
                trailing: ToneButton(
                  label: 'Copy',
                  kind: ToneButtonKind.secondary,
                  icon: 'copy',
                  compact: true,
                  onPressed: busy ? null : () => _copy(controller),
                ),
              ),
            ],
          ),
          if (desktop == DriveDesktop.linuxOther) ...[
            const SizedBox(height: 12),
            Text(_linuxPasswordCaption, style: context.toneBody),
          ],
          const SizedBox(height: 12),
          Text(
            'Only this computer can reach it. Each session gets a new token.',
            style: context.toneBody,
          ),
          if (status.portChanged) ...[
            const SizedBox(height: 12),
            Text(
              'This address is new. If the drive went missing, open it again.',
              style: context.toneBody,
            ),
          ],
          if (_openLabel != null) ...[
            const SizedBox(height: 12),
            ToneButton(
              label: _openLabel!,
              kind: ToneButtonKind.secondary,
              onPressed: busy || !status.serving ? null : controller.open,
            ),
          ],
          const SizedBox(height: 24),
          ToneGroup(
            label: 'In the drive',
            children: [
              for (final (title, subtitle, icon) in _topRows)
                ToneListRow(
                  title: title,
                  subtitle: subtitle,
                  leading: ToneRowGlyph(icon),
                  trailingChevron: false,
                  minHeight: 64,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Stays up in the menu bar and starts with Start at login.',
            style: context.toneBody,
          ),
        ] else ...[
          const SizedBox(height: 12),
          Text(
            'Only this computer can reach the drive.',
            style: context.toneBody,
          ),
        ],
      ],
    );
  }

  Widget _limitNotice(DriveController controller) {
    switch (state.fixResult) {
      case DriveFixResult.done:
        return ToneBanner(
          role: ToneRole.green,
          icon: 'circle-check',
          title: 'Limit raised to 4 GB',
          body: 'WebClient restarted. Large files open from the drive now.',
        );
      case DriveFixResult.cancelled:
      case DriveFixResult.failed:
        return ToneBanner(
          role: ToneRole.rose,
          icon: 'circle-alert',
          title: "Couldn't raise the limit",
          body:
              "Windows didn't change the limit. Open files in Syncter instead.",
          actionLabel: 'Try again',
          onAction: state.busy ? null : controller.fixWindowsLimit,
        );
      case null:
        final limit = state.windowsLimit;
        if (limit == null || limit.fixed) return const SizedBox.shrink();
        return ToneBanner(
          role: ToneRole.amber,
          title: 'This file is over 50 MB',
          body:
              "Bigger files fail to open from the drive. Open them in Syncter "
              'instead, or raise the Windows limit (needs an administrator).',
          actionLabel: 'Fix the limit',
          onAction: state.busy ? null : controller.fixWindowsLimit,
        );
    }
  }

  Future<void> _rename(BuildContext context, DriveController controller) async {
    final saved = await showToneSheet<String>(
      context,
      title: 'Drive name',
      builder: (_) => _RenameDriveForm(
        initial: state.status.name,
        onSave: controller.rename,
      ),
    );
    if (saved == null || !context.mounted) return;
    showToneToast(
      context,
      message: 'Saved. The new name shows the next time the drive starts.',
      type: ToneToastType.success,
    );
  }

  Future<void> _copy(DriveController controller) async {
    final text = await controller.addressToCopy();
    if (text == null) return;
    await Clipboard.setData(ClipboardData(text: text));
  }
}

/// The drive name sheet. Save stays off while the name is empty or unchanged.
/// An engine refusal keeps the sheet open with its message.
class _RenameDriveForm extends StatefulWidget {
  const _RenameDriveForm({required this.initial, required this.onSave});

  final String initial;
  final Future<String?> Function(String name) onSave;

  @override
  State<_RenameDriveForm> createState() => _RenameDriveFormState();
}

class _RenameDriveFormState extends State<_RenameDriveForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial,
  )..addListener(_changed);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _changed() => setState(() => _error = null);

  bool get _canSave {
    final value = _name.text.trim();
    return !_saving && value.isNotEmpty && value != widget.initial;
  }

  Future<void> _save() async {
    if (!_canSave) return;
    setState(() => _saving = true);
    final error = await widget.onSave(_name.text.trim());
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(_name.text.trim());
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: DriveKeys.renameName,
          controller: _name,
          label: 'Name',
          maxLength: 64,
          autofocus: true,
          errorText: _error,
          onFieldSubmitted: (_) => unawaited(_save()),
        ),
        const SizedBox(height: 20),
        ToneButton(
          key: DriveKeys.renameSave,
          label: 'Save',
          expand: true,
          onPressed: _canSave ? () => unawaited(_save()) : null,
        ),
      ],
    );
  }
}

/// Keys the drive name sheet's controls, for tests.
abstract final class DriveKeys {
  static const renameName = ValueKey('drive.rename-name');
  static const renameSave = ValueKey('drive.rename-save');
}
