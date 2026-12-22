import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import 'gate_ui.dart';

abstract final class TeamDeviceKeys {
  static const copySignIn = ValueKey('account.team-device.copy-sign-in');
  static const copyDaemon = ValueKey('account.team-device.copy-daemon');
}

/// The sign-in command for a headless daemon. The account email is a
/// placeholder: the user fills it in on the server.
const teamDeviceSignInCommand =
    'syncter account sign-in --email <email> --password-stdin';

/// Starts the daemon once the device is signed in.
const teamDeviceDaemonCommand = 'syncter daemon --headless';

/// Runs the team key hand-out on a server that stays on (decision 343).
class TeamDeviceScreen extends StatelessWidget {
  const TeamDeviceScreen({super.key, required this.workspaceName});

  final String workspaceName;

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Always-on team device',
      subtitle: workspaceName.isEmpty ? null : workspaceName,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ToneNote(
            'A headless syncter daemon signed in as a team device stays on and hands out team keys. An admin approves it with the number match.',
          ),
          const SizedBox(height: 20),
          const ToneSectionHeader('Set up on a server'),
          ToneCard(
            child: Column(
              children: [
                const ToneNote(
                  'Sign in the server with an admin account. For your own server, add --server with its address.',
                ),
                _CommandRow(
                  key: TeamDeviceKeys.copySignIn,
                  command: teamDeviceSignInCommand,
                ),
                const SizedBox(height: 8),
                const ToneNote(
                  'Start the daemon. It hands out team keys while it runs.',
                ),
                _CommandRow(
                  key: TeamDeviceKeys.copyDaemon,
                  command: teamDeviceDaemonCommand,
                ),
                const SizedBox(height: 8),
                const ToneNote('Tap the number shown on the new device.'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommandRow extends StatelessWidget {
  const _CommandRow({super.key, required this.command});

  final String command;

  @override
  Widget build(BuildContext context) {
    return ToneListRow(
      title: command,
      titleMaxLines: 3,
      titleStyle: const TextStyle(fontFamily: 'monospace', fontSize: 13),
      trailingChevron: false,
      trailing: ToneRowAction(
        label: 'Copy',
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: command));
          if (!context.mounted) return;
          showToneToast(
            context,
            message: 'Command copied',
            type: ToneToastType.success,
          );
        },
      ),
    );
  }
}
