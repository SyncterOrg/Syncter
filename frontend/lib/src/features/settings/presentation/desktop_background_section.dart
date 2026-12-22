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
import '../../../core/widgets/tone/tone_toggle.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// "In the background" on computers: Keep running in the menu bar and Start
/// at login (BG-2, plan §7.3).
class DesktopBackgroundSection extends ConsumerWidget {
  const DesktopBackgroundSection({super.key, required this.rowHeight});

  final double rowHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shell = ref.watch(desktopShellProvider);
    return ValueListenableBuilder<DesktopPreferences>(
      valueListenable: shell.preferences,
      builder: (context, prefs, _) {
        final status = shell.loginItemStatus();
        final loginOn = prefs.keepRunning && prefs.startAtLogin;
        final opensSettings =
            status == LoginItemStatus.needsApproval ||
            status == LoginItemStatus.turnedOffByOs;
        final loginEnabled =
            status != LoginItemStatus.disabledByKeepRunning &&
            status != LoginItemStatus.unsupported;
        final noTray =
            !shell.tray.isSupported && shell.platform == DesktopPlatform.linux;
        final noTrayCard = noTrayCopy();

        return ToneGroup(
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
              minHeight: rowHeight,
              trailingChevron: false,
              toggled: prefs.keepRunning,
              trailing: ToneToggle(
                value: prefs.keepRunning,
                onChanged: null,
                visualOnly: true,
              ),
              onTap: () => shell.setKeepRunning(!prefs.keepRunning),
            ),
            ToneListRow(
              title: 'Start at login',
              subtitle: _loginSubtitle(status, shell.platform),
              minHeight: rowHeight,
              trailingChevron: opensSettings,
              toggled: loginOn,
              trailing: opensSettings
                  ? null
                  : ToneToggle(
                      value: loginOn,
                      onChanged: null,
                      visualOnly: true,
                    ),
              onTap: opensSettings
                  ? () => _openLoginSettings(shell.platform)
                  : loginEnabled
                  ? () => shell.setStartAtLogin(!prefs.startAtLogin)
                  : null,
            ),
          ],
        );
      },
    );
  }
}

String _loginSubtitle(LoginItemStatus status, DesktopPlatform platform) {
  return switch (status) {
    LoginItemStatus.on => 'Syncter starts in the menu bar, without a window.',
    LoginItemStatus.off => 'Syncter does not start when you log in.',
    LoginItemStatus.disabledByKeepRunning =>
      'Start at login needs “Keep running in the menu bar” on.',
    LoginItemStatus.needsApproval =>
      'Needs approval in System Settings > Login Items.',
    LoginItemStatus.turnedOffByOs =>
      platform == DesktopPlatform.macos
          ? 'Turned off in System Settings > Login Items.'
          : 'Turned off in Task Manager > Startup apps.',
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
