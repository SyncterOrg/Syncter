import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/account_flow.dart';
import '../../account/presentation/gate_ui.dart';
import '../../account/presentation/sign_in_screen.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../setup/presentation/setup_screen.dart';

/// First run: one decision, two doors. Local-first, cloud second.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key, this.onCompleted});

  final VoidCallback? onCompleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;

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
    final deviceDoor = _ToneDoor(
      icon: ToneTile(
        icon: _isPhone ? 'smartphone' : 'laptop',
        role: ToneRole.device,
        size: 40,
      ),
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

    final cloudDoor = _ToneDoor(
      icon: const ToneTile(icon: 'cloud', role: ToneRole.cloud, size: 40),
      title: 'Cloud storage',
      description: 'Drive, OneDrive, Dropbox, S3.',
      action: 'Connect',
      onTap: openCloud,
    );

    final links = [
      ToneGateLink(
        label: 'Connect an existing backup',
        chevron: true,
        onTap: openCloud,
      ),
      ToneGateLink(
        label: 'Sign in to your account',
        chevron: true,
        onTap: () =>
            Navigator.of(context)
                .push(accountFlowRoute((_) => const SignInScreen())),
      ),
      ToneGateLink(
        label: 'Settings',
        chevron: true,
        bottomGap: 0,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const SettingsScreen(pushed: true),
          ),
        ),
      ),
    ];

    return ToneGateScaffold(
      title: 'Set up your first backup',
      subtitle: 'Step 1 of 3 · Choose where your backups are kept.',
      wordmark: true,
      art: ToneIllustrationSubject.first,
      headerArt: ToneIllustrationSubject.first,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 500;
          if (wide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 24),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: deviceDoor),
                    const SizedBox(width: 14),
                    Expanded(child: cloudDoor),
                  ],
                ),
                const SizedBox(height: 36),
                ...links,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 4),
              if (_isPhone) ...[
                cloudDoor,
                const SizedBox(height: 12),
                deviceDoor,
              ] else ...[
                deviceDoor,
                const SizedBox(height: 12),
                cloudDoor,
              ],
              const SizedBox(height: 36),
              ...links,
            ],
          );
        },
      ),
    );
  }
}

class _ToneDoor extends StatelessWidget {
  const _ToneDoor({
    required this.icon,
    required this.title,
    required this.description,
    required this.action,
    required this.onTap,
    this.enabled = true,
    this.unavailableReason,
  });

  final Widget icon;
  final String title;
  final String description;
  final String action;
  final VoidCallback? onTap;
  final bool enabled;
  final String? unavailableReason;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final effective = enabled ? onTap : null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: quietTappable(
        onTap: effective,
        borderRadius: BorderRadius.circular(ToneRadius.card),
        child: Container(
          constraints: const BoxConstraints(minHeight: 197),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: mono.surface,
            borderRadius: BorderRadius.circular(ToneRadius.card),
          ),
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: mono.line),
            borderRadius: BorderRadius.circular(ToneRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              icon,
              const SizedBox(height: 20),
              Text(
                title,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 18,
                  height: 24 / 18,
                  fontWeight: FontWeight.w600,
                  color: mono.ink,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                enabled ? description : (unavailableReason ?? description),
                style: context.toneBody,
              ),
              if (enabled) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    Text(
                      action,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        height: 18 / 13,
                        fontWeight: FontWeight.w600,
                        color: mono.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    QuietGlyph('arrow-right', size: 14, color: mono.muted),
                  ],
                ),
              ],
            ],
          ),
        ),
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
