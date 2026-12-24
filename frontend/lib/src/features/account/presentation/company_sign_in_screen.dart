import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../activity/application/job_results.dart';
import '../application/workspace_admin_providers.dart';
import '../application/workspace_providers.dart';
import '../data/engine_account.dart';
import '../data/workspace_admin_models.dart';
import 'account_messages.dart';
import 'gate_ui.dart';

abstract final class CompanySignInKeys {
  static const status = ValueKey('account.sso.status');
  static const enforce = ValueKey('account.sso.enforce');
  static const providerRow = ValueKey('account.sso.provider');
  static const issuer = ValueKey('account.sso.issuer');
  static const clientId = ValueKey('account.sso.client-id');
  static const clientSecret = ValueKey('account.sso.client-secret');
  static const requireSignIn = ValueKey('account.sso.require');
  static const save = ValueKey('account.sso.save');
  static const remove = ValueKey('account.sso.remove');
  static const confirmRemove = ValueKey('account.sso.confirm-remove');
  static const domain = ValueKey('account.sso.domain');
  static const redirectUri = ValueKey('account.sso.redirect-uri');

  static ValueKey<String> check(String domain) =>
      ValueKey('account.sso.check.$domain');
}

/// Company sign-in for one workspace. Before it is saved the screen is the
/// set-up form. Once saved it shows the status, the enforcement switch and
/// the provider row, which opens the form with [showForm].
class CompanySignInScreen extends ConsumerStatefulWidget {
  const CompanySignInScreen({
    super.key,
    required this.workspaceId,
    this.showForm = false,
  });

  final String workspaceId;
  final bool showForm;

  @override
  ConsumerState<CompanySignInScreen> createState() =>
      _CompanySignInScreenState();
}

class _CompanySignInScreenState extends ConsumerState<CompanySignInScreen> {
  final _issuer = TextEditingController();
  final _clientId = TextEditingController();
  // The secret is typed only. It is cleared after a save and never read back.
  final _clientSecret = TextEditingController();
  final _domain = TextEditingController();

  late final ProviderSubscription<AsyncValue<WorkspaceSso?>> _ssoSub;
  late final ProviderSubscription<AsyncValue<List<WorkspaceDomain>>> _domainSub;
  bool _seeded = false;
  // Set-up stays open after a save, so the DNS record stays in view.
  late bool _editing = widget.showForm;
  bool _domainSeeded = false;
  bool _requireSignIn = false;
  bool _busy = false;
  String? _error;
  String? _domainError;
  String? _checkError;

  @override
  void initState() {
    super.initState();
    // Fill the form once from the stored set-up; later edits stay as typed.
    _ssoSub = ref.listenManual<AsyncValue<WorkspaceSso?>>(
      workspaceSsoProvider(widget.workspaceId),
      (_, next) {
        if (_seeded || next.isLoading) return;
        _seeded = true;
        final sso = next.value;
        if (sso != null) {
          _issuer.text = sso.issuer;
          _clientId.text = sso.clientId;
          _requireSignIn = sso.requireSignIn;
        }
        if (mounted) setState(() {});
      },
      fireImmediately: true,
    );
    // The form edits the first domain; the others are only listed.
    _domainSub = ref.listenManual<AsyncValue<List<WorkspaceDomain>>>(
      workspaceDomainsProvider(widget.workspaceId),
      (_, next) {
        if (_domainSeeded || next.isLoading) return;
        _domainSeeded = true;
        final domains = next.value ?? const <WorkspaceDomain>[];
        if (domains.isNotEmpty) _domain.text = domains.first.domain;
        if (mounted) setState(() {});
      },
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _ssoSub.close();
    _domainSub.close();
    _issuer.dispose();
    _clientId.dispose();
    _clientSecret.dispose();
    _domain.dispose();
    super.dispose();
  }

  List<String> _storedDomains() => [
    for (final domain
        in ref.read(workspaceDomainsProvider(widget.workspaceId)).value ??
            const <WorkspaceDomain>[])
      domain.domain,
  ];

  /// Saves the set-up, then moves the domain: the new one is added first, and
  /// the old one goes only after that worked. A failed domain step keeps the
  /// saved set-up.
  Future<void> _save() async {
    if (_busy) return;
    final id = widget.workspaceId;
    final engine = ref.read(engineAccountProvider);
    final storedDomains = _storedDomains();
    final oldDomain = storedDomains.firstOrNull;
    final newDomain = _domain.text.trim().toLowerCase();
    // The page may be closed before the last step.
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
      _domainError = null;
    });
    var saved = false;
    try {
      await engine.workspaceSsoSave(
        workspaceId: id,
        issuer: _issuer.text.trim(),
        clientId: _clientId.text.trim(),
        clientSecret: _clientSecret.text,
        requireSignIn: _requireSignIn,
      );
      saved = true;
      if (mounted) {
        _clientSecret.clear();
        _editing = true;
      }
      container.invalidate(workspaceSsoProvider(id));
      if (newDomain != (oldDomain ?? '')) {
        try {
          if (newDomain.isNotEmpty && !storedDomains.contains(newDomain)) {
            await engine.workspaceDomainAdd(workspaceId: id, domain: newDomain);
          }
          if (oldDomain != null) {
            await engine.workspaceDomainRemove(
              workspaceId: id,
              domain: oldDomain,
            );
          }
        } finally {
          container.invalidate(workspaceDomainsProvider(id));
        }
      }
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Company sign-in was saved',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[CompanySignInScreen] save failed: $error');
      final text = accountErrorText(
        error,
        fallback: saved
            ? "Couldn't save the domain. Try again."
            : "Couldn't save company sign-in. Try again.",
      );
      if (mounted) {
        setState(() => saved ? _domainError = text : _error = text);
      } else {
        unawaited(
          container
              .read(jobResultsProvider.notifier)
              .report(
                message: saved
                    ? 'The company domain was not saved'
                    : 'Company sign-in was not saved',
                sub: text,
                type: ToneToastType.error,
              ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The switch on the overview. It saves the stored set-up with the new
  /// value; the secret is not sent, so the stored one stays.
  Future<void> _setRequireSignIn(WorkspaceSso sso, bool value) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceSsoSave(
            workspaceId: widget.workspaceId,
            issuer: sso.issuer,
            clientId: sso.clientId,
            requireSignIn: value,
          );
      ref.invalidate(workspaceSsoProvider(widget.workspaceId));
    } on Object catch (error) {
      debugPrint('[CompanySignInScreen] enforcement failed: $error');
      if (mounted) {
        setState(() {
          _error = accountErrorText(
            error,
            fallback: "Couldn't save company sign-in. Try again.",
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmRemove() async {
    final remove = await showToneSheet<bool>(
      context,
      title: 'Remove company sign-in?',
      subtitle: "People can't sign in with your provider any more.",
      builder: (sheetContext) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneButton(
            key: CompanySignInKeys.confirmRemove,
            label: 'Remove company sign-in',
            kind: ToneButtonKind.danger,
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          ToneGateLink(
            label: 'Not now',
            alignEnd: false,
            bottomGap: 0,
            onTap: () => Navigator.of(sheetContext).pop(),
          ),
        ],
      ),
    );
    if (remove == true && mounted) await _remove();
  }

  Future<void> _remove() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceSsoDelete(widget.workspaceId);
      ref.invalidate(workspaceSsoProvider(widget.workspaceId));
      _issuer.clear();
      _clientId.clear();
      _clientSecret.clear();
      _requireSignIn = false;
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Company sign-in was removed',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[CompanySignInScreen] remove failed: $error');
      if (mounted) {
        setState(() {
          _error = accountErrorText(
            error,
            fallback: "Couldn't remove company sign-in. Try again.",
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkDomain(String domain) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _checkError = null;
    });
    try {
      await ref
          .read(engineAccountProvider)
          .workspaceDomainVerify(
            workspaceId: widget.workspaceId,
            domain: domain,
          );
      ref.invalidate(workspaceDomainsProvider(widget.workspaceId));
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Domain verified',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      debugPrint('[CompanySignInScreen] check domain failed: $error');
      if (mounted) {
        setState(() {
          _checkError = accountErrorText(
            error,
            fallback: "Couldn't check the domain. Try again.",
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _copy(String value) {
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    showToneToast(context, message: 'Copied');
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.workspaceId;
    final workspaces = ref.watch(accountWorkspacesProvider);
    final workspace = _workspaceOf(workspaces, id);
    // Only the owner changes who can sign in for the company.
    final canManage = workspace?.role == 'owner';
    final sso = ref.watch(workspaceSsoProvider(id));
    final domains =
        ref.watch(workspaceDomainsProvider(id)).asData?.value ??
        const <WorkspaceDomain>[];
    final stored = sso.asData?.value;
    final overview = stored != null && !_editing ? stored : null;
    final loading = !_seeded || !_domainSeeded;

    return ToneGateScaffold(
      title: 'Company sign-in',
      subtitle: overview != null
          ? _overviewSubtitle(overview, domains)
          : 'OpenID Connect (OIDC) from your provider.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sso.hasError)
            ToneErrorNote(
              accountErrorText(
                sso.error!,
                fallback: "Couldn't load company sign-in. Try again.",
              ),
              size: 13,
            )
          else if (loading)
            const Center(child: CircularProgressIndicator())
          else if (overview != null)
            ..._overview(context, overview, domains, canManage)
          else
            ..._form(context, stored, domains, canManage),
        ],
      ),
    );
  }

  List<Widget> _overview(
    BuildContext context,
    WorkspaceSso sso,
    List<WorkspaceDomain> domains,
    bool canManage,
  ) {
    final mono = context.mono;
    final provider = _providerName(sso.issuer);
    final scope = domains.isEmpty ? '' : ' for ${domains.first.domain}';
    final domainList = domains.map((d) => d.domain).join(', ');
    return [
      if (_error != null) ...[
        ToneErrorNote(_error!, size: 13),
        const SizedBox(height: 12),
      ],
      if (sso.requireSignIn) ...[
        ToneCard(
          key: CompanySignInKeys.status,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QuietIcon('shield-check', size: 22, color: mono.ink),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Company sign-in is on', style: context.toneBody),
                      const SizedBox(height: 4),
                      Text(
                        'Members sign in with $provider. Email sign-in is off$scope.',
                        style: context.toneCaption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 28),
      ],
      const ToneSectionHeader('Enforcement'),
      const SizedBox(height: 12),
      ToneCard(
        child: ToneToggleRow(
          key: CompanySignInKeys.enforce,
          title: 'Require company sign-in',
          subtitle: sso.requireSignIn
              ? 'Email sign-in is off'
              : 'Email sign-in is on',
          value: sso.requireSignIn,
          enabled: canManage && !_busy,
          onChanged: (value) => _setRequireSignIn(sso, value),
        ),
      ),
      const SizedBox(height: 28),
      const ToneSectionHeader('Provider'),
      const SizedBox(height: 12),
      ToneCard(
        child: ToneListRow(
          key: CompanySignInKeys.providerRow,
          leading: QuietIcon('key-round', size: 22, color: mono.ink),
          title: provider,
          subtitle: ['OIDC', if (domainList.isNotEmpty) domainList].join(' · '),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => CompanySignInScreen(
                workspaceId: widget.workspaceId,
                showForm: true,
              ),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _form(
    BuildContext context,
    WorkspaceSso? stored,
    List<WorkspaceDomain> domains,
    bool canManage,
  ) {
    // The record is shown only while the saved domain is not yet confirmed.
    final pending = domains.isEmpty || domains.first.verified
        ? null
        : domains.first;
    return [
      ToneField(
        fieldKey: CompanySignInKeys.issuer,
        controller: _issuer,
        label: 'Issuer URL',
        hint: 'https://',
        enabled: canManage,
        keyboardType: TextInputType.url,
      ),
      const SizedBox(height: 16),
      ToneField(
        fieldKey: CompanySignInKeys.clientId,
        controller: _clientId,
        label: 'Client ID',
        enabled: canManage,
      ),
      const SizedBox(height: 16),
      ToneField(
        fieldKey: CompanySignInKeys.clientSecret,
        controller: _clientSecret,
        label: 'Client secret',
        obscureText: true,
        enabled: canManage,
        note: stored?.clientSecretSet == true
            ? 'Saved. Leave empty to keep it.'
            : null,
      ),
      const SizedBox(height: 16),
      ToneField(
        fieldKey: CompanySignInKeys.domain,
        controller: _domain,
        label: 'Domain',
        hint: 'example.com',
        note: 'People with this email domain see company sign-in.',
        enabled: canManage,
      ),
      if (_domainError != null) ...[
        const SizedBox(height: 12),
        ToneErrorNote(_domainError!, size: 13),
      ],
      if (pending != null) ...[
        const SizedBox(height: 12),
        Text(
          'Add this record at your DNS provider.',
          style: context.toneCaption,
        ),
        const SizedBox(height: 8),
        _recordRow(context, 'Name', pending.dnsName),
        _recordRow(context, 'Value', pending.dnsValue),
        if (_checkError != null) ...[
          const SizedBox(height: 8),
          ToneErrorNote(_checkError!, size: 13),
        ],
        const SizedBox(height: 12),
        ToneButton(
          key: CompanySignInKeys.check(pending.domain),
          label: 'Check',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: canManage && !_busy
              ? () => _checkDomain(pending.domain)
              : null,
        ),
      ],
      const SizedBox(height: 16),
      ToneCard(
        child: ToneToggleRow(
          key: CompanySignInKeys.requireSignIn,
          title: 'Require company sign-in',
          subtitle: "Members can't use email sign-in",
          value: _requireSignIn,
          enabled: canManage,
          onChanged: (value) => setState(() => _requireSignIn = value),
        ),
      ),
      const SizedBox(height: 16),
      if (_error != null) ...[
        ToneErrorNote(_error!, size: 13),
        const SizedBox(height: 12),
      ],
      ToneButton(
        key: CompanySignInKeys.save,
        label: 'Save company sign-in',
        expand: true,
        loading: _busy,
        onPressed: canManage && !_busy ? _save : null,
      ),
      if (stored != null) ...[
        const SizedBox(height: 12),
        ToneButton(
          key: CompanySignInKeys.remove,
          label: 'Remove company sign-in',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: canManage && !_busy ? _confirmRemove : null,
        ),
        const SizedBox(height: 16),
        ToneCard(
          child: ToneListRow(
            key: CompanySignInKeys.redirectUri,
            title: 'Redirect URI',
            subtitle: stored.redirectUri,
            trailingChevron: false,
            trailing: ToneLink(
              label: 'Copy',
              onTap: () => _copy(stored.redirectUri),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _recordRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(width: 52, child: Text(label, style: context.toneCaption)),
          Expanded(child: SelectableText(value, style: context.toneBody)),
          ToneLink(label: 'Copy', onTap: () => _copy(value)),
        ],
      ),
    );
  }
}

/// Names the provider from the issuer host. Other hosts are shown as they are.
String _providerName(String issuer) {
  final trimmed = issuer.trim();
  final host = Uri.tryParse(trimmed)?.host.toLowerCase() ?? '';
  if (host.isEmpty) return trimmed;
  bool under(String domain) => host == domain || host.endsWith('.$domain');
  if (under('okta.com')) return 'Okta';
  if (under('auth0.com')) return 'Auth0';
  if (under('login.microsoftonline.com')) return 'Entra ID';
  if (under('accounts.google.com')) return 'Google Workspace';
  return host;
}

String _overviewSubtitle(WorkspaceSso sso, List<WorkspaceDomain> domains) {
  return [
    _providerName(sso.issuer),
    if (domains.isNotEmpty) domains.first.domain,
  ].join(' · ');
}

AccountWorkspace? _workspaceOf(
  AsyncValue<List<AccountWorkspace>> workspaces,
  String workspaceId,
) {
  for (final workspace
      in workspaces.asData?.value ?? const <AccountWorkspace>[]) {
    if (workspace.id == workspaceId) return workspace;
  }
  return null;
}
