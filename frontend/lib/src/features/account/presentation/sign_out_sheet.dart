import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../app_lock/application/app_lock_controller.dart';
import '../../app_lock/data/app_lock_store.dart';
import '../application/account_sign_out.dart';
import '../data/engine_account.dart';
import 'account_messages.dart';

abstract final class SignOutKeys {
  static const confirm = ValueKey('account.sign-out.confirm');
}

/// Asks before this device signs out, says what stops here, and signs out.
/// Every "Sign out" of the app opens this sheet.
Future<void> showSignOutSheet(BuildContext context) async {
  final lock = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(appLockControllerProvider);
  final signedOut = await showToneSheet<bool>(
    context,
    title: 'Sign out of this device?',
    subtitle:
        'Its keys are removed from this device. Backups here stop until you '
        'sign in again.'
        '${lock.mode == AppLockMode.off ? '' : ' The app lock turns off.'}',
    builder: (_) => const _SignOutSheet(),
  );
  if (signedOut != true) return;
  // The open pages belong to the account that just left this device.
  for (final navigator in [
    ...tabNavigatorKeys.map((key) => key.currentState),
    rootNavigatorKey.currentState,
  ]) {
    navigator?.popUntil((route) => route.isFirst);
  }
}

class _SignOutSheet extends ConsumerStatefulWidget {
  const _SignOutSheet();

  @override
  ConsumerState<_SignOutSheet> createState() => _SignOutSheetState();
}

class _SignOutSheetState extends ConsumerState<_SignOutSheet> {
  SignOutCheck? _check;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() => _run(
    () async => _check = await ref.read(engineAccountProvider).signOutCheck(),
    "Couldn't check this device. Try again.",
  );

  Future<void> _signOut() => _run(() async {
    await ref.read(accountSignOutProvider.notifier).run();
    if (mounted) Navigator.of(context).pop(true);
  }, "Couldn't sign out this device. Try again.");

  Future<void> _run(Future<void> Function() action, String fallback) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failed;
    try {
      await action();
    } on Object catch (error) {
      debugPrint('[SignOutSheet] failed: ${error.runtimeType}');
      failed = accountErrorText(error, fallback: fallback);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failed;
    });
  }

  @override
  Widget build(BuildContext context) {
    final check = _check;
    return PopScope(
      // Closing the sheet does not stop a sign-out that runs.
      canPop: !_busy || check == null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (check != null)
            ToneGroup(
              children: [
                ToneListRow(
                  title: 'Backups that stop',
                  subtitle: _count(check.backupsStopping, 'backup'),
                  trailingChevron: false,
                ),
                if (check.keysNotMoved > 0)
                  ToneListRow(
                    title: 'Not in your account yet',
                    subtitle:
                        '${_count(check.keysNotMoved, 'item')}. Syncter saves '
                        '${check.keysNotMoved == 1 ? 'it' : 'them'} to your '
                        'account first.',
                    trailingChevron: false,
                  ),
              ],
            )
          else if (_error == null)
            const ToneProgressBar(indeterminate: true),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ToneErrorNote(_error!, size: 13),
          ],
          const SizedBox(height: 16),
          ToneButton(
            key: SignOutKeys.confirm,
            label: check == null && _error != null ? 'Try again' : 'Sign out',
            kind: ToneButtonKind.danger,
            expand: true,
            loading: _busy && check != null,
            onPressed: _busy
                ? null
                : check == null
                ? _load
                : _signOut,
          ),
          const SizedBox(height: 12),
          ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            expand: true,
            onPressed: _busy && check != null
                ? null
                : () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }

  static String _count(int count, String noun) => switch (count) {
    0 => 'None',
    1 => '1 $noun',
    _ => '$count ${noun}s',
  };
}
