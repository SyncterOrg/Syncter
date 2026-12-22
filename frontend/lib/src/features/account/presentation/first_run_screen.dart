import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'gate_ui.dart';
import 'server_address_sheet.dart';
import 'sign_in_screen.dart';
import 'sign_up_screen.dart';

/// The first run, before any setup: Sign in and Create account, with "Use
/// without an account" under them. The web build needs an account, so it
/// shows only the first two.
class FirstRunScreen extends ConsumerStatefulWidget {
  const FirstRunScreen({
    super.key,
    this.allowNoAccount = !kIsWeb,
    this.sessionEnded = false,
  });

  /// False on the web build, which has no local vault.
  final bool allowNoAccount;

  /// The engine dropped this device's session: say so above the buttons.
  final bool sessionEnded;

  @override
  ConsumerState<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends ConsumerState<FirstRunScreen> {
  String? _error;
  bool _busy = false;

  Future<void> _useWithoutAccount() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // A sign-up that stopped at the email code would keep the vault from
      // getting a recovery key of its own.
      final account = ref.read(engineAccountProvider);
      final status = await account.status();
      if (status.signedIn && !status.emailVerified) {
        await account.signOutThisDevice();
      }
      if (!mounted) return;
      // Moves the gate to the recovery key screen, which replaces this one.
      await ref.read(vaultGateControllerProvider.notifier).createVault();
    } on FfiException catch (error) {
      debugPrint('[FirstRunScreen] vault setup failed: ${error.code}');
      if (!mounted) return;
      setState(() => _error = "Couldn't set up your vault. Try again.");
    } on Object catch (error) {
      debugPrint('[FirstRunScreen] vault setup failed: $error');
      if (!mounted) return;
      setState(() => _error = "Couldn't set up your vault. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openSignIn() {
    Navigator.of(context).push(accountFlowRoute((_) => const SignInScreen()));
  }

  void _openSignUp() {
    Navigator.of(context).push(accountFlowRoute((_) => const SignUpScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Welcome to Syncter',
      subtitle: widget.allowNoAccount
          ? 'Sign in to use your account on other devices, or use Syncter without one.'
          : 'Sign in to use Syncter, or create an account.',
      wordmark: true,
      art: ToneIllustrationSubject.first,
      headerArt: ToneIllustrationSubject.first,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.sessionEnded) ...[
            const ToneBanner(
              role: ToneRole.amber,
              title: 'This session ended. Sign in again.',
            ),
            const SizedBox(height: 16),
          ],
          ToneButton(
            label: 'Sign in',
            expand: true,
            onPressed: _busy ? null : _openSignIn,
          ),
          const SizedBox(height: 12),
          ToneButton(
            label: 'Create account',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : _openSignUp,
          ),
          if (widget.allowNoAccount) ...[
            const SizedBox(height: 20),
            ToneGateLink(
              label: 'Use without an account',
              bottomGap: 0,
              onTap: _busy ? null : _useWithoutAccount,
            ),
          ],
          ServerAddressLink(enabled: !_busy),
          if (_error != null) ...[
            const SizedBox(height: 16),
            ToneErrorNote(_error!, size: 13),
          ],
        ],
      ),
    );
  }
}
