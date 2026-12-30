import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/time_formatters.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/passkey_flows.dart';
import '../../account/application/passkey_providers.dart';
import '../../account/application/two_step_status_provider.dart';
import '../../account/data/engine_account.dart';
import '../../account/data/passkey_platform_base.dart';
import '../../account/presentation/account_messages.dart';
import 'tone_form_widgets.dart';
import 'two_step_screen.dart';

abstract final class PasskeysKeys {
  static const addPasskey = ValueKey('settings.passkeys.add-passkey');
  static const addSecurityKey = ValueKey('settings.passkeys.add-security-key');
  static const addPasskeyLink = ValueKey('settings.passkeys.add-passkey-link');
  static const addKeyLink = ValueKey('settings.passkeys.add-key-link');
  static const webOnly = ValueKey('settings.passkeys.web-only');
  static const retry = ValueKey('settings.passkeys.retry');
  static const promptCancel = ValueKey('settings.passkeys.prompt-cancel');
  static const nameField = ValueKey('settings.passkeys.name');
  static const nameSave = ValueKey('settings.passkeys.name-save');
  static ValueKey<String> row(String id) =>
      ValueKey('settings.passkeys.row.$id');
  static ValueKey<String> remove(String id) =>
      ValueKey('settings.passkeys.remove.$id');
}

/// The result of the security key prompt sheet: the key made, or the error
/// that stopped it. Both null when the person cancelled.
typedef _PromptResult = ({AccountPasskeyRegistered? added, Object? error});

/// Passkeys and security keys on the account. A key opens backups when it has
/// a key copy and counts as a two-step method either way.
class PasskeysScreen extends ConsumerStatefulWidget {
  const PasskeysScreen({super.key});

  @override
  ConsumerState<PasskeysScreen> createState() => _PasskeysScreenState();
}

class _PasskeysScreenState extends ConsumerState<PasskeysScreen> {
  bool _busy = false;

  void _setBusy(bool busy) {
    if (!mounted) return;
    setState(() => _busy = busy);
  }

  void _fail(Object error, {required String fallback}) {
    if (!mounted) return;
    showToneToast(
      context,
      message: accountErrorText(error, fallback: fallback),
      type: ToneToastType.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final supported = ref.watch(passkeyPlatformProvider).supported;
    final list = ref.watch(accountPasskeysProvider);
    return QuietPage(
      maxWidth: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneSettingsHeader(
            title: 'Passkeys and security keys',
            subtitle: 'Opens backups. Counts as a two-step method.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 20),
          switch (list) {
            AsyncData(:final value) => _buildList(
              context,
              value,
              supported: supported,
            ),
            AsyncError(:final error) => _buildLoadError(context, error),
            _ => const ToneSkeleton(
              rows: 3,
              semanticsLabel: 'Loading passkeys and security keys',
            ),
          },
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    List<AccountPasskey> keys, {
    required bool supported,
  }) {
    if (keys.isEmpty) return _buildEmpty(context, supported: supported);
    final passkeys = keys.where((key) => !key.isSecurityKey).toList();
    final securityKeys = keys.where((key) => key.isSecurityKey).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          context,
          title: 'Passkeys',
          items: passkeys,
          supported: supported,
          addKey: PasskeysKeys.addPasskeyLink,
          onAdd: _addPasskey,
        ),
        _section(
          context,
          title: 'Security keys',
          items: securityKeys,
          supported: supported,
          addKey: PasskeysKeys.addKeyLink,
          onAdd: _addSecurityKey,
        ),
        if (!supported) _webOnlyNote(context),
      ],
    );
  }

  Widget _section(
    BuildContext context, {
    required String title,
    required List<AccountPasskey> items,
    required bool supported,
    required ValueKey<String> addKey,
    required VoidCallback onAdd,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: ToneSectionLabel(title)),
            if (supported)
              ToneLink(
                key: addKey,
                label: '+ Add',
                color: ToneRole.device.accent(Theme.of(context).brightness),
                onTap: _busy ? null : onAdd,
              ),
          ],
        ),
        if (items.isNotEmpty)
          ToneGroupCard(
            children: [for (final key in items) _row(context, key)],
          ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _row(BuildContext context, AccountPasskey key) {
    final origin = key.provider.isNotEmpty
        ? key.provider
        : (key.isSecurityKey ? 'Security key' : 'Passkey');
    final added = key.createdAt == null
        ? ''
        : ' · Added ${_addedText(key.createdAt!)}';
    return ToneListRow(
      key: PasskeysKeys.row(key.id),
      title: key.name,
      subtitle: [
        '$origin$added',
        if (!key.prfCopy) "Works for signing in. Can't open backups.",
      ].join('\n'),
      minHeight: 64,
      trailingChevron: false,
      onTap: () => unawaited(_rename(key)),
      trailing: ToneLink(
        key: PasskeysKeys.remove(key.id),
        label: 'Remove',
        color: ToneRole.rose.accent(Theme.of(context).brightness),
        onTap: _busy ? null : () => unawaited(_remove(key)),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context, {required bool supported}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneIllustration(ToneIllustrationSubject.protected, size: 140),
        const SizedBox(height: 16),
        Text(
          'No keys yet',
          textAlign: TextAlign.center,
          style: context.toneCardTitle,
        ),
        const SizedBox(height: 6),
        Text(
          'Add a passkey or a security key to this account.',
          textAlign: TextAlign.center,
          style: context.toneBody,
        ),
        const SizedBox(height: 24),
        if (supported) ...[
          ToneButton(
            key: PasskeysKeys.addPasskey,
            label: 'Add a passkey',
            expand: true,
            onPressed: _busy ? null : _addPasskey,
          ),
          const SizedBox(height: 12),
          ToneButton(
            key: PasskeysKeys.addSecurityKey,
            label: 'Add a security key',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : _addSecurityKey,
          ),
        ] else
          _webOnlyNote(context),
      ],
    );
  }

  Widget _webOnlyNote(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ToneNote(
        'Adding a passkey needs the web app for now.',
        key: PasskeysKeys.webOnly,
      ),
    );
  }

  Widget _buildLoadError(BuildContext context, Object error) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          accountErrorText(
            error,
            fallback: "Passkeys couldn't be loaded. Try again.",
          ),
          style: context.toneBody,
        ),
        const SizedBox(height: 12),
        ToneLink(
          key: PasskeysKeys.retry,
          color: ToneRole.device.accent(Theme.of(context).brightness),
          fontSize: 14,
          fontWeight: FontWeight.w600,
          padding: const EdgeInsets.only(bottom: 16),
          label: 'Try again',
          onTap: () => ref.invalidate(accountPasskeysProvider),
        ),
      ],
    );
  }

  /// Starts a key with the engine. A key is a second step, so the server may ask
  /// for a code first. Null when the person closed that question.
  Future<Map<String, dynamic>?> _begin({
    required String kind,
    required String name,
    required String title,
  }) {
    final engine = ref.read(engineAccountProvider);
    return addWithSecondStepCode(
      context,
      title: title,
      sendCode: engine.twoStepEmailSend,
      add: (code) =>
          engine.passkeyRegisterBegin(kind: kind, name: name, code: code),
    );
  }

  Future<void> _addPasskey() async {
    if (_busy) return;
    _setBusy(true);
    try {
      final options = await _begin(
        kind: 'passkey',
        name: 'Passkey',
        title: 'Add a passkey',
      );
      if (options == null || !mounted) return;
      final added = await addPasskeyFlow(
        engine: ref.read(engineAccountProvider),
        platform: ref.read(passkeyPlatformProvider),
        abort: PasskeyAbort(),
        options: options,
      );
      if (added == null) return;
      await _finishAdd(added, securityKey: false);
    } on Object catch (error) {
      debugPrint('[PasskeysScreen] add passkey failed: $error');
      _fail(error, fallback: "Couldn't add the passkey. Try again.");
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _addSecurityKey() async {
    if (_busy) return;
    _setBusy(true);
    try {
      final options = await _begin(
        kind: 'security_key',
        name: 'Security key',
        title: 'Add a security key',
      );
      if (options == null || !mounted) return;
      final result = await showToneSheet<_PromptResult>(
        context,
        barrierDismissible: false,
        builder: (_) => _SecurityKeyPrompt(options),
      );
      if (result == null) return;
      if (result.error != null) {
        _fail(
          result.error!,
          fallback: "Couldn't add the security key. Try again.",
        );
        return;
      }
      final added = result.added;
      if (added == null) return;
      await _finishAdd(added, securityKey: true);
    } on Object catch (error) {
      debugPrint('[PasskeysScreen] add security key failed: $error');
      _fail(error, fallback: "Couldn't add the security key. Try again.");
    } finally {
      _setBusy(false);
    }
  }

  /// Names the new key, then tells the person when it cannot open backups.
  Future<void> _finishAdd(
    AccountPasskeyRegistered added, {
    required bool securityKey,
  }) async {
    final defaultKeyName = securityKey ? 'Security key' : 'Passkey';
    final name = await showToneSheet<String>(
      context,
      title: securityKey ? 'Name this security key' : 'Name this passkey',
      subtitle: 'It helps you tell your keys apart.',
      builder: (_) => _NameSheet(
        initial: defaultKeyName,
        submitLabel: securityKey ? 'Save security key' : 'Save passkey',
      ),
    );
    var named = true;
    if (name != null && name != defaultKeyName) {
      try {
        await ref
            .read(engineAccountProvider)
            .passkeyRename(added.passkey.id, name);
      } on Object catch (error) {
        debugPrint('[PasskeysScreen] name not saved: ${error.runtimeType}');
        named = false;
      }
    }
    ref.invalidate(accountPasskeysProvider);
    ref.invalidate(accountTwoStepStatusProvider);
    if (!mounted) return;
    if (!named) {
      showToneToast(
        context,
        message: "Added, but the name wasn't saved. Tap the key to rename it.",
        type: ToneToastType.error,
      );
      return;
    }
    if (!added.prfSupported) {
      showToneToast(
        context,
        message: "Saved. Works for signing in. Can't open backups.",
        type: ToneToastType.success,
      );
    }
  }

  Future<void> _rename(AccountPasskey key) async {
    final name = await showToneSheet<String>(
      context,
      title: key.isSecurityKey ? 'Rename security key' : 'Rename passkey',
      builder: (_) => _NameSheet(initial: key.name, submitLabel: 'Save'),
    );
    if (name == null || name == key.name) return;
    try {
      await ref.read(engineAccountProvider).passkeyRename(key.id, name);
      ref.invalidate(accountPasskeysProvider);
    } on Object catch (error) {
      debugPrint('[PasskeysScreen] rename failed: $error');
      _fail(error, fallback: "Couldn't rename. Try again.");
    }
  }

  /// Asks for a code, then removes the key: whoever holds an open app must not
  /// be able to take away a way to sign in.
  Future<void> _remove(AccountPasskey key) async {
    final account = ref.read(engineAccountProvider);
    final removed = await showToneSheet<bool>(
      context,
      title: 'Remove ${key.name}?',
      builder: (_) => TwoStepCodeSheet(
        intro:
            'Enter a code from your authenticator app, your email or a backup '
            'code to remove it.',
        sendCode: account.twoStepEmailSend,
        submitLabel: key.isSecurityKey
            ? 'Remove security key'
            : 'Remove passkey',
        submit: (code) async {
          await account.passkeyRemove(key.id, code: code);
          return null;
        },
      ),
    );
    if (removed != true) return;
    ref.invalidate(accountPasskeysProvider);
    ref.invalidate(accountTwoStepStatusProvider);
    if (!mounted) return;
    showToneToast(
      context,
      message: 'Removed ${key.name}',
      type: ToneToastType.success,
    );
  }

  String _addedText(DateTime when) {
    final local = when.toLocal();
    final year = local.year == DateTime.now().year ? '' : ' ${local.year}';
    return '${local.day} ${monthNames[local.month - 1]}$year';
  }
}

/// The security key sheet. It runs the registration while open: step 1 asks
/// for the key, step 2 asks for a touch. Cancel aborts the prompt.
class _SecurityKeyPrompt extends ConsumerStatefulWidget {
  const _SecurityKeyPrompt(this.options);

  /// What the engine started the key with.
  final Map<String, dynamic> options;

  @override
  ConsumerState<_SecurityKeyPrompt> createState() => _SecurityKeyPromptState();
}

class _SecurityKeyPromptState extends ConsumerState<_SecurityKeyPrompt> {
  final _abort = PasskeyAbort();
  Timer? _stepTimer;
  int _step = 1;

  @override
  void initState() {
    super.initState();
    // The browser does not say when the key is inserted, so step 2 follows
    // after a second.
    _stepTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) setState(() => _step = 2);
    });
    unawaited(_register());
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    super.dispose();
  }

  Future<void> _register() async {
    try {
      final added = await addPasskeyFlow(
        engine: ref.read(engineAccountProvider),
        platform: ref.read(passkeyPlatformProvider),
        abort: _abort,
        options: widget.options,
      );
      // A cancel already closed the sheet; a late answer must not close again.
      if (!mounted || _abort.aborted) return;
      Navigator.of(context).pop<_PromptResult>((added: added, error: null));
    } on Object catch (error) {
      debugPrint('[PasskeysScreen] security key prompt failed: $error');
      if (!mounted || _abort.aborted) return;
      Navigator.of(context).pop<_PromptResult>((added: null, error: error));
    }
  }

  void _cancel() {
    _abort.abort();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final accent = ToneRole.device.accent(brightness);
    final heading = _step == 1
        ? 'Insert your security key'
        : 'Touch your security key';
    return PopScope(
      // The system's back closes the sheet; the browser must stop asking too.
      onPopInvokedWithResult: (_, result) {
        if (result == null) _abort.abort();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(heading, style: context.toneSheetTitle),
          const SizedBox(height: 4),
          Text('Step $_step of 2', style: context.toneCaption),
          const SizedBox(height: 14),
          Row(
            children: [
              _stepPill(active: true, accent: accent),
              const SizedBox(width: 6),
              _stepPill(active: _step == 2, accent: accent),
            ],
          ),
          const SizedBox(height: 24),
          Center(
            child: ToneLink(
              key: PasskeysKeys.promptCancel,
              label: 'Cancel',
              onTap: _cancel,
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _stepPill({required bool active, required Color accent}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: active ? 24 : 8,
      height: 4,
      decoration: BoxDecoration(
        color: active ? accent : accent.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// A name for a key, with one field and a save button. Pops the trimmed name.
class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.initial, required this.submitLabel});

  final String initial;
  final String submitLabel;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _name = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _name.text.trim();
    if (value.isEmpty || value.runes.length > 64) {
      setState(() => _error = 'Use 1 to 64 characters for the name.');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: PasskeysKeys.nameField,
          controller: _name,
          label: 'Name',
          maxLength: 64,
          autofocus: true,
          errorText: _error,
          onFieldSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 20),
        ToneButton(
          key: PasskeysKeys.nameSave,
          label: widget.submitLabel,
          expand: true,
          onPressed: _submit,
        ),
      ],
    );
  }
}
