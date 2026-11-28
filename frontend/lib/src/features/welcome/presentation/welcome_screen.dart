import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../setup/presentation/setup_screen.dart';

/// First run: one decision, two doors. Local-first, cloud second.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key, this.onCompleted});

  final VoidCallback? onCompleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;
    final wide = MediaQuery.sizeOf(context).width > 760;

    void openLocal() {
      final navigator = Navigator.of(context);
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SetupScreen(
            startLocalSetup: true,
            onCompleted: () {
              navigator.popUntil((route) => route.isFirst);
              onCompleted?.call();
            },
          ),
        ),
      );
    }

    void openCloud() {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));
    }

    final localReason = support.isAvailable
        ? null
        : kIsWeb
        ? 'Not available in the browser.'
        : support.unavailableReason ?? 'Not available on this platform.';
    final deviceDoor = QuietDoor(
      icon: const RoleIcon(QuietRole.device, size: 40),
      title: _thisDeviceLabel(),
      // A backup kept only on the phone is lost with the phone; say so.
      description: _isPhone
          ? "Stays on this phone, so it won't help if the phone is lost."
          : 'A folder or an external drive.',
      action: 'Set up',
      enabled: support.isAvailable,
      unavailableReason: localReason,
      onTap: support.isAvailable ? openLocal : null,
    );

    final cloudDoor = QuietDoor(
      icon: const RoleIcon(QuietRole.cloud, size: 40),
      title: 'Cloud storage',
      description: 'Drive, OneDrive, Dropbox, S3.',
      action: 'Connect',
      onTap: openCloud,
    );

    return QuietPage(
      maxWidth: 880,
      vertical: 72,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QuietWordmark(),
          SizedBox(height: wide ? 76 : 52),
          Text(
            'Set up your first backup.',
            style: context.quietDisplay.copyWith(
              fontSize: wide ? 32 : 27,
              height: 1.16,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Step 1 of 3 · Choose where your backups are kept.',
            style: context.quietBodySm.copyWith(fontSize: 14),
          ),
          const SizedBox(height: 40),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: deviceDoor),
                const SizedBox(width: 14),
                Expanded(child: cloudDoor),
              ],
            )
          else if (_isPhone) ...[
            cloudDoor,
            const SizedBox(height: 12),
            deviceDoor,
          ] else ...[
            deviceDoor,
            const SizedBox(height: 12),
            cloudDoor,
          ],
          const SizedBox(height: 36),
          QuietLink(label: 'Connect an existing backup', onTap: openCloud),
        ],
      ),
    );
  }
}

bool get _isPhone =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

/// "This Mac", "This PC", "This phone" … for the on-device door.
String _thisDeviceLabel() => switch (defaultTargetPlatform) {
  TargetPlatform.macOS => 'This Mac',
  TargetPlatform.iOS => 'This device',
  TargetPlatform.android => 'This phone',
  _ => 'This computer',
};
