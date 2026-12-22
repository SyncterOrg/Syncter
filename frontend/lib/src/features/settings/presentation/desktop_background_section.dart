import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/desktop/desktop_preferences.dart';
import '../../../core/desktop/desktop_shell.dart';
import '../../../core/desktop/desktop_shell_provider.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// "In the background" on computers: Keep running in the menu bar and Start
/// at login.
class DesktopBackgroundSection extends ConsumerStatefulWidget {
  const DesktopBackgroundSection({super.key, required this.rowHeight});

  final double rowHeight;

  @override
  ConsumerState<DesktopBackgroundSection> createState() =>
      _DesktopBackgroundSectionState();
}

class _DesktopBackgroundSectionState
    extends ConsumerState<DesktopBackgroundSection> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The login item can change in the system's own settings meanwhile.
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = ref.watch(desktopShellProvider);
    return ValueListenableBuilder<DesktopPreferences>(
      valueListenable: shell.preferences,
      builder: (context, prefs, _) {
        final status = shell.loginItemStatus();
        final loginOn = status == LoginItemStatus.on;
        final opensSettings =
            status == LoginItemStatus.needsApproval ||
            status == LoginItemStatus.turnedOffByOs;
        final loginEnabled = loginOn || status == LoginItemStatus.off;
        final noTray =
            !shell.tray.isSupported && shell.platform == DesktopPlatform.linux;
        final noTrayCard = noTrayCopy();

        final loginRow = ToneListRow(
          title: 'Start at login',
          subtitle: _loginSubtitle(status, shell.platform),
          minHeight: widget.rowHeight,
          trailingChevron: opensSettings,
          toggled: loginOn,
          trailing: opensSettings
              ? null
              : ToneToggle(value: loginOn, onChanged: null, visualOnly: true),
          onTap: opensSettings
              ? () => unawaited(_repairLoginItem(shell, status))
              : loginEnabled
              ? () => unawaited(shell.setStartAtLogin(!loginOn))
              : null,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneGroup(
              label: 'In the background',
              children: [
                if (noTray)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ToneBanner(
                      role: ToneRole.amber,
                      title: noTrayCard.title ?? '',
                      body: noTrayCard.message,
                    ),
                  ),
                ToneListRow(
                  title: 'Keep running in the menu bar',
                  subtitle: prefs.keepRunning
                      ? 'Closing the window keeps Syncter running, so backups go on.'
                      : 'Closing the window quits Syncter.',
                  minHeight: widget.rowHeight,
                  trailingChevron: false,
                  toggled: prefs.keepRunning,
                  trailing: ToneToggle(
                    value: prefs.keepRunning,
                    onChanged: null,
                    visualOnly: true,
                  ),
                  onTap: () =>
                      unawaited(shell.setKeepRunning(!prefs.keepRunning)),
                ),
                if (loginEnabled || opensSettings)
                  loginRow
                else
                  Opacity(opacity: 0.5, child: loginRow),
              ],
            ),
            if (!prefs.keepRunning) ...[
              if (status == LoginItemStatus.disabledByKeepRunning) ...[
                const SizedBox(height: 10),
                const ToneNote(
                  'Start at login needs “Keep running in the menu bar” on.',
                ),
              ],
              const SizedBox(height: 12),
              const ToneBanner(
                role: ToneRole.amber,
                title: 'Backups stop when you close the window',
                body:
                    'Turn on “Keep running in the menu bar” to back up on '
                    'schedule.',
              ),
            ],
          ],
        );
      },
    );
  }
}

/// macOS lists only items that are registered, so add it again first: the
/// person may have removed it there. Then the system's page switches it on.
Future<void> _repairLoginItem(
  DesktopShell shell,
  LoginItemStatus status,
) async {
  if (status == LoginItemStatus.needsApproval) {
    await shell.setStartAtLogin(true);
    if (shell.loginItemStatus() == LoginItemStatus.on) return;
  }
  await _openLoginSettings(shell.platform);
}

String _loginSubtitle(LoginItemStatus status, DesktopPlatform platform) {
  return switch (status) {
    LoginItemStatus.on || LoginItemStatus.disabledByKeepRunning =>
      'Syncter starts in the menu bar, without a window.',
    LoginItemStatus.off => 'Syncter does not start when you log in.',
    LoginItemStatus.needsApproval =>
      'Needs approval in System Settings > Login Items.',
    LoginItemStatus.turnedOffByOs =>
      'Turned off in Task Manager > Startup apps.',
    LoginItemStatus.unsupported =>
      platform == DesktopPlatform.macos
          ? 'Needs macOS 13 or later.'
          : 'Not available on this desktop.',
  };
}

Future<void> _openLoginSettings(DesktopPlatform platform) async {
  final url = switch (platform) {
    DesktopPlatform.macos =>
      'x-apple.systempreferences:com.apple.LoginItems-Settings.extension',
    DesktopPlatform.windows => 'ms-settings:startupapps',
    DesktopPlatform.linux => null,
  };
  if (url == null) return;
  try {
    await launchUrl(Uri.parse(url));
  } on Object catch (error) {
    debugPrint(
      '[DesktopBackgroundSection] settings link failed: ${error.runtimeType}',
    );
  }
}
