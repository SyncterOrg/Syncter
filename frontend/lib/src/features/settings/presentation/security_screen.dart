import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../account/application/account_status_provider.dart';
import '../../account/application/two_step_status_provider.dart';
import '../../account/presentation/change_password_screen.dart';
import '../../account/presentation/delete_account_screen.dart';
import 'tone_form_widgets.dart';
import 'two_step_screen.dart';

abstract final class SecurityKeys {
  static const twoStep = ValueKey('settings.security.two-step');
  static const changePassword = ValueKey('settings.security.change-password');
  static const deleteAccount = ValueKey('settings.security.delete-account');
}

/// Account security: two-step verification, the password and account deletion.
class SecurityScreen extends ConsumerWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(engineAccountStatusProvider).asData?.value;
    final signedIn = status?.signedIn == true;
    return QuietPage(
      maxWidth: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneSettingsHeader(
            title: 'Account security',
            subtitle: 'Protect how you sign in to Syncter.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 20),
          if (signedIn)
            ..._buildAccount(context, ref, hasPassword: status!.hasPassword),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  /// Two-step verification, password and deletion live with the account. The
  /// password row shows only for accounts that have a password.
  List<Widget> _buildAccount(
    BuildContext context,
    WidgetRef ref, {
    required bool hasPassword,
  }) {
    final twoStep = ref.watch(accountTwoStepStatusProvider);
    return [
      ToneGroup(
        label: 'Account',
        children: [
          ToneListRow(
            key: SecurityKeys.twoStep,
            title: 'Two-factor authentication',
            subtitle: switch (twoStep) {
              AsyncData(:final value) => value.enabled ? 'On' : 'Off',
              AsyncError() => "Couldn't load. Try again.",
              _ => 'Checking…',
            },
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TwoStepScreen()),
            ),
          ),
          if (hasPassword)
            ToneListRow(
              key: SecurityKeys.changePassword,
              title: 'Change password',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ChangePasswordScreen(),
                ),
              ),
            ),
          ToneListRow(
            key: SecurityKeys.deleteAccount,
            title: 'Delete account',
            subtitle: 'Deletes your account and its keys at once.',
            danger: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const DeleteAccountScreen(),
              ),
            ),
          ),
        ],
      ),
    ];
  }
}
