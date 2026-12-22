import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../settings/presentation/two_step_screen.dart';
import '../application/account_status_provider.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import 'account_flow.dart';
import 'account_messages.dart';
import 'gate_ui.dart';
import 'sign_in_screen.dart';
import 'space_sheets.dart';

/// The invite token of a `<server>/invite/<token>` page address, or null.
String? inviteTokenOf(Uri uri) {
  final segments = uri.pathSegments;
  if (segments.length != 2 || segments.first != 'invite') return null;
  final token = segments.last.trim();
  return token.isEmpty ? null : token;
}

abstract final class JoinKeys {
  static const open = ValueKey('account.join.open');
  static const signIn = ValueKey('account.join.sign-in');
  static const twoStep = ValueKey('account.join.two-step');
  static const workspaces = ValueKey('account.join.workspaces');
}

/// The team keys for a workspace this device has just joined. Shows
/// "Waiting for your team" until a team device hands over the key, then
/// "Team backups ready". Each device of the member shows it until then.
class TeamWaitScreen extends ConsumerStatefulWidget {
  const TeamWaitScreen({super.key, required this.workspaceId});

  final String workspaceId;

  @override
  ConsumerState<TeamWaitScreen> createState() => _TeamWaitScreenState();
}

class _TeamWaitScreenState extends ConsumerState<TeamWaitScreen> {
  // A team device hands over the key within seconds to minutes; the list
  // is re-read at this rate while the screen is open.
  static const _poll = Duration(seconds: 15);

  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_poll, (_) {
      ref.invalidate(accountWorkspacesProvider);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _openTwoStep() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const TwoStepScreen()),
    );
    if (mounted) ref.invalidate(accountWorkspacesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final workspaces = ref.watch(accountWorkspacesProvider);
    AccountWorkspace? workspace;
    for (final w in workspaces.value ?? const <AccountWorkspace>[]) {
      if (w.id == widget.workspaceId) workspace = w;
    }
    final name = workspace?.name ?? '';

    final Widget body;
    if (workspace == null && workspaces.hasValue) {
      body = _Message(
        illustration: ToneIllustrationSubject.offline,
        title: 'Not in this workspace',
        text: "This workspace isn't available any more. Ask an admin for a new invite.",
        action: ToneButton(
          label: 'Done',
          expand: true,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      );
    } else if (workspace == null && workspaces.hasError) {
      body = ToneGateRetry(
        message: accountErrorText(
          workspaces.error!,
          fallback: "Couldn't load the workspace. Try again.",
        ),
        onRetry: () => ref.invalidate(accountWorkspacesProvider),
      );
    } else if (workspace == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (workspace.twoFactorRequired) {
      body = _Message(
        illustration: ToneIllustrationSubject.protected,
        title: 'Turn on two-step verification',
        text: '$name asks every member for it. Its backups open here after you turn it on.',
        action: ToneButton(
          key: JoinKeys.twoStep,
          label: 'Turn it on',
          expand: true,
          onPressed: _openTwoStep,
        ),
      );
    } else if (workspace.pendingApproval) {
      body = _Message(
        illustration: ToneIllustrationSubject.protected,
        title: 'Waiting for approval',
        text:
            'An admin of $name must approve you. Then a team device hands over the keys.',
      );
    } else if (workspace.waitingForTeam) {
      body = const _Message(
        illustration: ToneIllustrationSubject.sync,
        title: 'Waiting for your team',
        text: "A team device will hand you the keys when it's online. Usually a few seconds.",
      );
    } else {
      body = _Message(
        illustration: ToneIllustrationSubject.done,
        title: 'Team backups ready',
        text: 'Any team device made your key copy. $name backups are ready.',
        action: ToneButton(
          key: JoinKeys.open,
          label: 'Open $name',
          expand: true,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      );
    }

    return ToneGateScaffold(
      title: name.isEmpty ? 'Workspace' : name,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: body,
    );
  }
}

/// Opened from `<server>/invite/<token>`: joins the workspace, then shows the
/// waiting or ready screen. Signed out, it asks the person to sign in first.
class JoinInviteScreen extends ConsumerStatefulWidget {
  const JoinInviteScreen({super.key, required this.token});

  final String token;

  @override
  ConsumerState<JoinInviteScreen> createState() => _JoinInviteScreenState();
}

class _JoinInviteScreenState extends ConsumerState<JoinInviteScreen> {
  String? _error;
  String? _errorCode;
  bool _busy = false;
  bool _needsSignIn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _join());
  }

  Future<void> _join() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _needsSignIn = false;
    });
    try {
      final status = await ref.refresh(engineAccountStatusProvider.future);
      if (!status.signedIn || status.sessionExpired) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _needsSignIn = true;
        });
        return;
      }
      final joined = await ref
          .read(engineAccountProvider)
          .workspaceAccept(widget.token);
      ref.invalidate(accountWorkspacesProvider);
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => TeamWaitScreen(workspaceId: joined.id),
        ),
      );
    } on Object catch (error) {
      debugPrint('[JoinInviteScreen] accept failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _inviteErrorText(error);
        _errorCode = error is FfiException ? error.code : null;
      });
    }
  }

  Future<void> _signIn() async {
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(accountFlowRoute((_) => const SignInScreen()));
    if (!mounted) return;
    await _join();
  }

  Future<void> _turnOnTwoStep() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const TwoStepScreen()),
    );
    if (!mounted) return;
    await _join();
  }

  Future<void> _showWorkspaces() async {
    await showSpaceSwitcherSheet(context);
    if (mounted) unawaited(Navigator.of(context).maybePop());
  }

  /// The way on after a refusal. An invite that is used up or meant for
  /// another address has none: the text says what to do.
  Widget? _wayOn() => switch (_errorCode) {
    'invite_not_found' ||
    'invite_expired' ||
    'invite_email_mismatch' => null,
    'already_member' => ToneButton(
      key: JoinKeys.workspaces,
      label: 'Show my workspaces',
      expand: true,
      onPressed: _showWorkspaces,
    ),
    'two_factor_required' => ToneButton(
      key: JoinKeys.twoStep,
      label: 'Turn it on',
      expand: true,
      onPressed: _turnOnTwoStep,
    ),
    _ => ToneButton(
      label: 'Try again',
      expand: true,
      onPressed: () => unawaited(_join()),
    ),
  };

  @override
  Widget build(BuildContext context) {
    return ToneGateScaffold(
      title: 'Join workspace',
      subtitle: _needsSignIn ? 'Sign in or create an account to join.' : null,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_error != null) ...[
            ToneErrorNote(_error!, size: 13),
            const SizedBox(height: 16),
            ?_wayOn(),
          ],
          if (_needsSignIn)
            ToneButton(
              key: JoinKeys.signIn,
              label: 'Sign in',
              expand: true,
              onPressed: _signIn,
            ),
        ],
      ),
    );
  }
}

String _inviteErrorText(Object error) {
  final code = error is FfiException ? error.code : null;
  return switch (code) {
    'invite_not_found' =>
      'This invite was already used or turned off. Ask for a new one.',
    'invite_expired' => 'This invite has expired. Ask for a new one.',
    'invite_email_mismatch' =>
      'This invite was sent to another address. Sign in with that address.',
    'already_member' => 'You are already in this workspace.',
    'two_factor_required' =>
      'Turn on two-step verification to join this workspace.',
    _ => accountErrorText(
      error,
      fallback: "Couldn't join the workspace. Try again.",
    ),
  };
}

class _Message extends StatelessWidget {
  const _Message({
    required this.illustration,
    required this.title,
    required this.text,
    this.action,
  });

  final ToneIllustrationSubject illustration;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: ToneIllustration(illustration, size: 220)),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        ToneBody(text),
        if (action != null) ...[const SizedBox(height: 24), action!],
      ],
    );
  }
}
