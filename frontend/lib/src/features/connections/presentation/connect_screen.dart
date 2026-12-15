import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../auth/data/sync_client_service.dart';
import '../../settings/presentation/tone_form_widgets.dart';
import '../../setup/presentation/repository_create_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../application/connect_controller.dart';
import '../data/connection_service.dart';
import '../domain/static_connection_config.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  final String? reconnectConnectionId;

  const ConnectScreen({super.key, this.reconnectConnectionId});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  bool _handledCompletion = false;
  bool _startedReconnect = false;
  _ProviderAttempt? _lastAttempt;
  String? _selectedProvider;
  _ProviderAttempt? _paneAttempt;

  @override
  void initState() {
    super.initState();
    final reconnectId = widget.reconnectConnectionId;
    if (reconnectId == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startedReconnect) return;
      _startedReconnect = true;
      ref
          .read(connectControllerProvider.notifier)
          .startReconnect(connectionId: reconnectId);
    });
  }

  void _showProviderSheet(String provider, {_ProviderAttempt? initialAttempt}) {
    final isCloudflare = provider == 'cloudflare';
    if (MediaQuery.sizeOf(context).width >= 1200) {
      // Desktop: the provider form replaces the illustration card in the
      // right-hand pane instead of opening a side panel.
      setState(() {
        _selectedProvider = provider;
        _paneAttempt = initialAttempt;
      });
      return;
    }

    showToneSheet<void>(
      context,
      title: _sheetTitleFor(provider),
      showClose: true,
      builder: (ctx) => _ProviderSheet(
        provider: provider,
        isCloudflareGuided: isCloudflare,
        ref: ref,
        initialAttempt: initialAttempt,
        onAttempt: (attempt) => _lastAttempt = attempt,
        onStartFailed: _showStartFailure,
      ),
    );
  }

  void _showStartFailure(Object error) {
    if (!mounted) return;
    debugPrint('[ConnectScreen] start failed: $error');
    showToneToast(
      context,
      message: uiErrorMessage(
        error,
        fallback:
            'Could not start the connection. Check the details and try again.',
      ),
      type: ToneToastType.error,
      actionLabel: 'Retry',
      onAction: _retryConnect,
    );
  }

  void _retryConnect() {
    final attempt = _lastAttempt;
    final reconnectId = widget.reconnectConnectionId;
    ref.read(connectControllerProvider.notifier).cancel();

    if (attempt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showProviderSheet(attempt.provider, initialAttempt: attempt);
      });
      return;
    }

    if (reconnectId != null) {
      unawaited(
        ref
            .read(connectControllerProvider.notifier)
            .startReconnect(connectionId: reconnectId)
            .catchError((Object error) {
              debugPrint('[ConnectScreen] reconnect retry failed: $error');
              if (!mounted) return;
              showToneToast(
                context,
                message: uiErrorMessage(
                  error,
                  fallback: 'Could not reconnect. Please try again.',
                ),
                type: ToneToastType.error,
              );
            }),
      );
    }
  }

  void _closeError() {
    ref.read(connectControllerProvider.notifier).cancel();
    if (mounted) {
      setState(() {
        _selectedProvider = null;
        _paneAttempt = null;
      });
    }
  }

  void _openLocalSetup() {
    ref.read(connectControllerProvider.notifier).cancel();
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SetupScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    ref.listen<AsyncValue<ConnectProgressState>>(connectControllerProvider, (
      previous,
      next,
    ) {
      final step = next.value?.step ?? ConnectStep.idle;

      if (step != ConnectStep.done) {
        _handledCompletion = false;
        return;
      }
      if (_handledCompletion) return;
      _handledCompletion = true;
      _lastAttempt = null;

      final connectionId = next.value?.resultConnectionId;
      // Stay on the navigator this screen was pushed into: setup runs either
      // full-screen or inside the Backup or Files tab.
      final navigator = Navigator.of(context);

      Future.delayed(
        reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
        () {
          if (!mounted) return;
          ref.read(connectControllerProvider.notifier).cancel();

          if (widget.reconnectConnectionId != null) {
            navigator.pop();
            return;
          }

          if (connectionId != null) {
            ref
                .read(connectionServiceProvider)
                .getConnection(connectionId)
                .then((connection) {
                  if (!mounted || connection == null) return;
                  navigator.pushReplacement(
                    MaterialPageRoute(
                      builder: (_) =>
                          RepositoryCreateScreen(connection: connection),
                    ),
                  );
                });
          }
        },
      );
    });

    final connectState = ref.watch(connectControllerProvider);
    final status = connectState.value ?? const ConnectProgressState.idle();
    final step = status.step;
    final modalActive = step != ConnectStep.idle || connectState.hasError;

    return Scaffold(
      backgroundColor: context.mono.canvas,
      body: modalActive
          ? _ConnectOverlay(
              status: status,
              error: connectState.error,
              provider: _lastAttempt?.provider ?? status.provider,
              buckets: step == ConnectStep.selectBucket
                  ? ref.read(connectControllerProvider.notifier).pendingBuckets
                  : const <({String accountId, String bucketName})>[],
              onSelectBucket: step == ConnectStep.selectBucket
                  ? (bucket) => ref
                        .read(connectControllerProvider.notifier)
                        .selectR2Bucket(bucket)
                  : null,
              onRetry:
                  _lastAttempt != null || widget.reconnectConnectionId != null
                  ? _retryConnect
                  : null,
              onUseThisDevice:
                  widget.reconnectConnectionId == null &&
                      RepositoryCapabilities.canCreateLocalRepository
                  ? _openLocalSetup
                  : null,
              onClose: _closeError,
            )
          : _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    final groups = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: 'Use cloud storage',
          subtitle: 'Connect a provider you already use.',
          onBack: () => Navigator.maybePop(context),
        ),
        const SizedBox(height: 24),
        ToneGroup(
          label: 'Cloud',
          children: [
            _providerRow(
              provider: 'google',
              title: 'Google Drive',
              leading: const ToneTile(provider: 'google-drive'),
            ),
            _providerRow(
              provider: 'onedrive',
              title: 'OneDrive',
              leading: const ToneTile(provider: 'onedrive'),
            ),
            _providerRow(
              provider: 'dropbox',
              title: 'Dropbox',
              leading: const ToneTile(provider: 'dropbox'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ToneGroup(
          label: 'Object storage',
          children: [
            _providerRow(
              provider: 'cloudflare',
              title: 'Cloudflare R2',
              leading: const ToneTile(provider: 'cloudflare'),
            ),
            _providerRow(
              provider: 'b2',
              title: 'Backblaze B2',
              leading: const ToneTile(provider: 'backblaze'),
            ),
            _providerRow(
              provider: 's3',
              title: 'S3 compatible',
              leading: const ToneTile(provider: 's3'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ToneGroup(
          label: 'Self-hosted',
          children: [
            _providerRow(
              provider: 'sftp',
              title: 'SFTP',
              leading: const ToneTile(icon: 'server', role: ToneRole.device),
            ),
            _providerRow(
              provider: 'smb',
              title: 'SMB',
              leading: const ToneTile(icon: 'server', role: ToneRole.device),
            ),
            _providerRow(
              provider: 'webdav',
              title: 'WebDAV',
              leading: const ToneTile(icon: 'network', role: ToneRole.device),
            ),
          ],
        ),
      ],
    );
    if (!wide) return QuietPage(maxWidth: 560, child: groups);
    final selectedProvider = _selectedProvider;
    final Widget right;
    if (selectedProvider == null) {
      right = Container(
        height: 684,
        decoration: BoxDecoration(
          color: context.mono.surface,
          border: Border.all(color: context.mono.line),
          borderRadius: BorderRadius.circular(ToneRadius.card),
        ),
        alignment: Alignment.center,
        child: const ToneIllustration(
          ToneIllustrationSubject.connect,
          size: 420,
        ),
      );
    } else {
      final attempt = _paneAttempt;
      right = Container(
        height: 684,
        decoration: BoxDecoration(
          color: context.mono.surface,
          border: Border.all(color: context.mono.line),
          borderRadius: BorderRadius.circular(ToneRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 26, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _sheetTitleFor(selectedProvider),
                      style: context.toneSheetTitle,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => setState(() {
                      _selectedProvider = null;
                      _paneAttempt = null;
                    }),
                    icon: QuietGlyph('x', size: 18, color: context.mono.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(36, 0, 36, 32),
                child: _ProviderSheet(
                  key: ValueKey(
                    'desktop-pane-$selectedProvider-${attempt?.hashCode ?? 0}',
                  ),
                  provider: selectedProvider,
                  isCloudflareGuided: selectedProvider == 'cloudflare',
                  ref: ref,
                  initialAttempt: attempt,
                  embedded: true,
                  onAttempt: (attempt) => _lastAttempt = attempt,
                  onStartFailed: _showStartFailure,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 460, child: groups),
          const SizedBox(width: 60),
          Expanded(child: right),
        ],
      ),
    );
  }

  Widget _providerRow({
    required String provider,
    required String title,
    required Widget leading,
  }) {
    final row = ToneListRow(
      key: AppTestKeys.provider(provider),
      title: title,
      leading: leading,
      minHeight: 48,
      verticalPadding: 4,
      selected: _selectedProvider == provider,
      onTap: () => _showProviderSheet(provider),
    );
    if (_selectedProvider != provider) return row;
    return ColoredBox(color: context.mono.raised, child: row);
  }
}

// ── Provider attempt values ──────────────────────────────────────────────────

/// The non-secret fields of one connection attempt.
///
/// Secrets are deliberately not stored here: a retry re-opens the sheet with
/// everything the user typed except passwords, keys, and tokens.
class _ProviderAttempt {
  final String provider;
  final bool isCloudflareGuided;
  final bool useCustomProviderCredentials;
  final String customClientId;
  final String host;
  final String port;
  final String username;
  final String domain;
  final String url;
  final String webdavVendor;
  final String s3Provider;
  final String region;
  final String sftpKeyFile;

  const _ProviderAttempt({
    required this.provider,
    required this.isCloudflareGuided,
    this.useCustomProviderCredentials = false,
    this.customClientId = '',
    this.host = '',
    this.port = '',
    this.username = '',
    this.domain = '',
    this.url = '',
    this.webdavVendor = 'other',
    this.s3Provider = 'Other',
    this.region = '',
    this.sftpKeyFile = '',
  });
}

String _sheetTitleFor(String provider) {
  switch (provider) {
    case 'google':
      return 'Connect Google Drive';
    case 'onedrive':
      return 'Connect Microsoft OneDrive';
    case 'dropbox':
      return 'Connect Dropbox';
    case 'cloudflare':
      return 'Connect Cloudflare R2';
    case 's3':
      return 'Connect S3-compatible storage';
    case 'b2':
      return 'Connect Backblaze B2';
    case 'sftp':
      return 'Connect SFTP';
    case 'smb':
      return 'Connect SMB / CIFS';
    case 'webdav':
      return 'Connect WebDAV';
    default:
      return 'Connect Cloud Storage';
  }
}

// ── Provider sheet ───────────────────────────────────────────────────────────

class _ProviderSheet extends StatefulWidget {
  final String provider;
  final bool isCloudflareGuided;
  final WidgetRef ref;
  final _ProviderAttempt? initialAttempt;
  final ValueChanged<_ProviderAttempt>? onAttempt;
  final ValueChanged<Object>? onStartFailed;
  final bool embedded;

  const _ProviderSheet({
    super.key,
    required this.provider,
    required this.isCloudflareGuided,
    required this.ref,
    this.initialAttempt,
    this.onAttempt,
    this.onStartFailed,
    this.embedded = false,
  });

  @override
  State<_ProviderSheet> createState() => _ProviderSheetState();
}

class _ProviderSheetState extends State<_ProviderSheet> {
  final _cfApiTokenCtrl = TextEditingController();
  final _customClientIdCtrl = TextEditingController();
  final _customClientSecretCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _backendPasswordCtrl = TextEditingController();
  final _domainCtrl = TextEditingController(text: 'WORKGROUP');
  final _urlCtrl = TextEditingController();
  final _regionCtrl = TextEditingController(text: 'us-east-1');
  final _accessKeyCtrl = TextEditingController();
  final _secretKeyCtrl = TextEditingController();
  final _accountCtrl = TextEditingController();
  final _b2KeyCtrl = TextEditingController();
  final _sftpKeyFileCtrl = TextEditingController();
  final _sftpKeyPassphraseCtrl = TextEditingController();

  bool _isLoading = false;
  bool _useCustomProviderCredentials = false;
  String _s3Provider = 'Other';
  String _webdavVendor = 'other';
  final Set<String> _revealed = <String>{};

  @override
  void initState() {
    super.initState();
    final attempt = widget.initialAttempt;
    if (attempt == null) {
      return;
    }

    _useCustomProviderCredentials = attempt.useCustomProviderCredentials;
    _customClientIdCtrl.text = attempt.customClientId;
    _hostCtrl.text = attempt.host;
    _portCtrl.text = attempt.port;
    _usernameCtrl.text = attempt.username;
    if (attempt.domain.isNotEmpty) {
      _domainCtrl.text = attempt.domain;
    }
    _urlCtrl.text = attempt.url;
    _webdavVendor = attempt.webdavVendor;
    _s3Provider = attempt.s3Provider;
    if (attempt.region.isNotEmpty) {
      _regionCtrl.text = attempt.region;
    }
    _sftpKeyFileCtrl.text = attempt.sftpKeyFile;
  }

  @override
  void dispose() {
    _cfApiTokenCtrl.dispose();
    _customClientIdCtrl.dispose();
    _customClientSecretCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _usernameCtrl.dispose();
    _backendPasswordCtrl.dispose();
    _domainCtrl.dispose();
    _urlCtrl.dispose();
    _regionCtrl.dispose();
    _accessKeyCtrl.dispose();
    _secretKeyCtrl.dispose();
    _accountCtrl.dispose();
    _b2KeyCtrl.dispose();
    _sftpKeyFileCtrl.dispose();
    _sftpKeyPassphraseCtrl.dispose();
    super.dispose();
  }

  bool get _isOAuthProvider =>
      widget.provider == 'google' ||
      widget.provider == 'onedrive' ||
      widget.provider == 'dropbox';

  bool get _isStaticProvider =>
      widget.provider == 's3' ||
      widget.provider == 'b2' ||
      widget.provider == 'sftp' ||
      widget.provider == 'smb' ||
      widget.provider == 'webdav';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isOAuthProvider) ...[
            const ToneSectionLabel('OAuth app'),
            const SizedBox(height: 8),
            ToneSelectField<String>(
              value: _useCustomProviderCredentials ? 'custom' : 'server',
              options: const [
                ToneSelectOption(value: 'server', label: 'Server-managed app'),
                ToneSelectOption(value: 'custom', label: 'Custom OAuth app'),
              ],
              onChanged: _isLoading
                  ? null
                  : (value) => setState(() {
                      _useCustomProviderCredentials = value == 'custom';
                    }),
            ),
            if (_useCustomProviderCredentials) ...[
              const SizedBox(height: 16),
              _field(
                _customClientIdCtrl,
                'Custom OAuth client ID',
                hint: 'Paste the client ID',
              ),
              const SizedBox(height: 16),
              _secretField(
                _customClientSecretCtrl,
                'Custom OAuth client secret',
                hint: 'Paste the client secret',
              ),
            ],
            const SizedBox(height: 24),
          ],
          if (widget.isCloudflareGuided) ...[
            const ToneSectionLabel('Cloudflare'),
            const SizedBox(height: 8),
            _secretField(
              _cfApiTokenCtrl,
              'API token',
              hint: 'Paste your API token',
              helper: 'Create at dash.cloudflare.com → My Profile → API Tokens',
            ),
            const SizedBox(height: 24),
          ],
          if (_isStaticProvider) ...[
            const ToneSectionLabel('Storage details'),
            const SizedBox(height: 8),
            ..._buildStaticFields(),
            const SizedBox(height: 24),
          ],
          ToneButton(
            key: AppTestKeys.connectionSubmit,
            label: widget.isCloudflareGuided
                ? 'Fetch buckets'
                : _isStaticProvider
                ? 'Save connection'
                : 'Sign in',
            loading: _isLoading,
            expand: true,
            onPressed: _onConnect,
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    Key? fieldKey,
    String? hint,
    bool obscure = false,
    String? helper,
    TextInputType? keyboardType,
    VoidCallback? onToggleObscure,
  }) {
    return ToneField(
      controller: ctrl,
      fieldKey: fieldKey,
      label: label,
      hint: hint,
      note: helper,
      obscureText: obscure,
      keyboardType: keyboardType,
      enabled: !_isLoading,
      trailing: onToggleObscure == null
          ? null
          : IconButton(
              tooltip: obscure ? 'Show password' : 'Hide password',
              onPressed: _isLoading ? null : onToggleObscure,
              icon: QuietGlyph(
                obscure ? 'eye' : 'eye-off',
                size: 18,
                color: context.mono.muted,
              ),
            ),
    );
  }

  Widget _secretField(
    TextEditingController ctrl,
    String label, {
    Key? fieldKey,
    String? hint,
    String? helper,
    TextInputType? keyboardType,
  }) {
    final revealed = _revealed.contains(label);
    return _field(
      ctrl,
      label,
      fieldKey: fieldKey,
      hint: hint,
      helper: helper,
      keyboardType: keyboardType,
      obscure: !revealed,
      onToggleObscure: () => setState(() {
        if (!_revealed.remove(label)) _revealed.add(label);
      }),
    );
  }

  List<Widget> _buildStaticFields() {
    final fields = <Widget>[];
    void addField(
      TextEditingController controller,
      String name,
      String label, {
      String? hint,
      bool secret = false,
      String? helper,
      TextInputType? keyboardType,
    }) {
      if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
      final fieldKey = AppTestKeys.connectionField(name);
      fields.add(
        secret
            ? _secretField(
                controller,
                label,
                fieldKey: fieldKey,
                hint: hint,
                helper: helper,
                keyboardType: keyboardType,
              )
            : _field(
                controller,
                label,
                fieldKey: fieldKey,
                hint: hint,
                helper: helper,
                keyboardType: keyboardType,
              ),
      );
    }

    switch (widget.provider) {
      case 's3':
        if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
        fields.add(
          ToneSelectField<String>(
            label: 'S3 provider',
            fieldKey: AppTestKeys.connectionField('s3-provider'),
            value: _s3Provider,
            options: const [
              ToneSelectOption(value: 'AWS', label: 'Amazon S3'),
              ToneSelectOption(value: 'Minio', label: 'MinIO'),
              ToneSelectOption(value: 'Ceph', label: 'Ceph'),
              ToneSelectOption(value: 'Wasabi', label: 'Wasabi'),
              ToneSelectOption(value: 'Other', label: 'Other compatible'),
            ],
            onChanged: _isLoading
                ? null
                : (value) => setState(() => _s3Provider = value ?? 'Other'),
          ),
        );
        addField(
          _urlCtrl,
          'url',
          'Endpoint URL',
          hint: 'https://s3.example.com',
          keyboardType: TextInputType.url,
        );
        addField(_regionCtrl, 'region', 'Region', hint: 'us-east-1');
        addField(_accessKeyCtrl, 'access-key', 'Access key ID', secret: true);
        addField(
          _secretKeyCtrl,
          'secret-key',
          'Secret access key',
          secret: true,
        );
        break;
      case 'b2':
        addField(_accountCtrl, 'account', 'Application key ID', secret: true);
        addField(_b2KeyCtrl, 'key', 'Application key', secret: true);
        break;
      case 'sftp':
        _portCtrl.text = _portCtrl.text.isEmpty ? '22' : _portCtrl.text;
        addField(_hostCtrl, 'host', 'SSH host', hint: 'sftp.example.com');
        addField(_portCtrl, 'port', 'Port', keyboardType: TextInputType.number);
        addField(_usernameCtrl, 'username', 'SSH username');
        addField(
          _backendPasswordCtrl,
          'password',
          'Connection password',
          secret: true,
          helper: 'Supply a password, a private key file, or both.',
        );
        addField(
          _sftpKeyFileCtrl,
          'key-file',
          'Private key file (optional)',
          hint: '/home/user/.ssh/id_ed25519',
        );
        addField(
          _sftpKeyPassphraseCtrl,
          'key-passphrase',
          'Private key passphrase (optional)',
          secret: true,
        );
        break;
      case 'smb':
        _portCtrl.text = _portCtrl.text.isEmpty ? '445' : _portCtrl.text;
        addField(_hostCtrl, 'host', 'SMB host', hint: 'fileserver.local');
        addField(_portCtrl, 'port', 'Port', keyboardType: TextInputType.number);
        addField(_usernameCtrl, 'username', 'SMB username');
        addField(_domainCtrl, 'domain', 'Domain', hint: 'WORKGROUP');
        addField(
          _backendPasswordCtrl,
          'password',
          'Connection password',
          secret: true,
        );
        break;
      case 'webdav':
        addField(
          _urlCtrl,
          'url',
          'WebDAV URL',
          hint: 'https://example.com/remote.php/dav/files/user/',
          keyboardType: TextInputType.url,
        );
        if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
        fields.add(
          ToneSelectField<String>(
            label: 'WebDAV vendor',
            fieldKey: AppTestKeys.connectionField('webdav-vendor'),
            value: _webdavVendor,
            options: const [
              ToneSelectOption(value: 'other', label: 'Generic'),
              ToneSelectOption(value: 'nextcloud', label: 'Nextcloud'),
              ToneSelectOption(value: 'owncloud', label: 'ownCloud'),
              ToneSelectOption(value: 'rclone', label: 'rclone server'),
              ToneSelectOption(value: 'sharepoint', label: 'SharePoint'),
            ],
            onChanged: _isLoading
                ? null
                : (value) => setState(() => _webdavVendor = value ?? 'other'),
          ),
        );
        addField(_usernameCtrl, 'username', 'Username (optional)');
        addField(
          _backendPasswordCtrl,
          'password',
          'Password (optional)',
          secret: true,
        );
        break;
    }
    return fields;
  }

  Future<void> _onConnect() async {
    final apiToken = _cfApiTokenCtrl.text.trim();
    final customClientId = _customClientIdCtrl.text.trim();
    final customClientSecret = _customClientSecretCtrl.text.trim();

    if (widget.isCloudflareGuided) {
      if (apiToken.isEmpty) {
        showToneToast(
          context,
          message: 'Cloudflare API Token is required',
          type: ToneToastType.warning,
        );
        return;
      }
    }

    if (_useCustomProviderCredentials &&
        customClientSecret.isNotEmpty &&
        customClientId.isEmpty) {
      showToneToast(
        context,
        message: 'Client ID is required when saving a custom OAuth app',
        type: ToneToastType.warning,
      );
      return;
    }

    setState(() => _isLoading = true);
    var connectionStarted = false;

    try {
      StaticConnectionConfig? staticConfig;
      Map<String, String>? staticRcloneConfig;
      if (_isStaticProvider) {
        staticConfig = StaticConnectionConfig(
          provider: widget.provider,
          host: _hostCtrl.text,
          port: _portCtrl.text,
          username: _usernameCtrl.text,
          password: _backendPasswordCtrl.text,
          domain: _domainCtrl.text,
          url: _urlCtrl.text,
          webdavVendor: _webdavVendor,
          s3Provider: _s3Provider,
          region: _regionCtrl.text,
          accessKey: _accessKeyCtrl.text,
          secretKey: _secretKeyCtrl.text,
          account: _accountCtrl.text,
          key: _b2KeyCtrl.text,
          sftpKeyFile: _sftpKeyFileCtrl.text,
          sftpKeyPassphrase: _sftpKeyPassphraseCtrl.text,
        );
        staticRcloneConfig = staticConfig.toRcloneConfig();
      }

      if (_isOAuthProvider &&
          _useCustomProviderCredentials &&
          customClientId.isNotEmpty) {
        await widget.ref
            .read(syncClientServiceProvider)
            .saveCustomOAuthApp(
              provider: widget.provider,
              clientId: customClientId,
              clientSecret: customClientSecret,
            );
      }

      final notifier = widget.ref.read(connectControllerProvider.notifier);
      if (!mounted) return;

      widget.onAttempt?.call(
        _ProviderAttempt(
          provider: widget.provider,
          isCloudflareGuided: widget.isCloudflareGuided,
          useCustomProviderCredentials: _useCustomProviderCredentials,
          customClientId: customClientId,
          host: _hostCtrl.text.trim(),
          port: _portCtrl.text.trim(),
          username: _usernameCtrl.text.trim(),
          domain: _domainCtrl.text.trim(),
          url: _urlCtrl.text.trim(),
          webdavVendor: _webdavVendor,
          s3Provider: _s3Provider,
          region: _regionCtrl.text.trim(),
          sftpKeyFile: _sftpKeyFileCtrl.text.trim(),
        ),
      );

      if (!widget.embedded) Navigator.pop(context);
      connectionStarted = true;

      if (widget.isCloudflareGuided) {
        await notifier.startCloudflareGuided(apiToken: apiToken);
      } else if (_isStaticProvider) {
        await notifier.startWithStaticConfig(
          provider: widget.provider,
          rcloneConfig: staticRcloneConfig!,
          displayName: staticConfig!.displayName,
        );
      } else {
        await notifier.startOAuth(
          provider: widget.provider,
          useCustomProviderCredentials: _useCustomProviderCredentials,
          clientIdHint: customClientId.isNotEmpty ? customClientId : null,
        );
      }
    } catch (error) {
      debugPrint('[ConnectSheet] start failed: $error');
      if (!connectionStarted) {
        // The sheet is still open, so keep the correction in place instead of
        // replacing the form with an error overlay.
        if (!mounted) return;
        setState(() => _isLoading = false);
        final message = error is FormatException
            ? error.message
            : uiErrorMessage(
                error,
                fallback: 'Check the connection details and try again.',
              );
        showToneToast(context, message: message, type: ToneToastType.error);
        return;
      }
      widget.onStartFailed?.call(error);
    }
  }
}

// ── OAuth overlay ────────────────────────────────────────────────────────────

class _ConnectOverlay extends StatelessWidget {
  final ConnectProgressState status;
  final Object? error;
  final String provider;
  final VoidCallback? onRetry;
  final VoidCallback? onUseThisDevice;
  final VoidCallback? onClose;
  final List<({String accountId, String bucketName})> buckets;
  final ValueChanged<String>? onSelectBucket;

  const _ConnectOverlay({
    required this.status,
    required this.error,
    this.provider = '',
    this.onRetry,
    this.onUseThisDevice,
    this.onClose,
    this.buckets = const [],
    this.onSelectBucket,
  });

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final content = error != null
        ? _errorContent(context)
        : status.step == ConnectStep.selectBucket
        ? _bucketContent(context)
        : _progressContent(context);
    return ColoredBox(
      color: mono.canvas,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 64).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: content,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _progressContent(BuildContext context) {
    final stages = _connectStagesFor(
      provider.isEmpty ? status.provider : provider,
    );
    final current = status.currentStage < 1
        ? 1
        : status.currentStage.clamp(1, stages.length);
    final active = (current - 1).clamp(0, stages.length - 1);
    final fraction = current / stages.length;
    return AccessibleStatus(
      message: '${status.title}. ${status.detail}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ToneSteps(count: stages.length, active: active, role: ToneRole.cloud),
          const SizedBox(height: 24),
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.connect, size: 200),
          ),
          const SizedBox(height: 20),
          Text(
            status.title,
            textAlign: TextAlign.center,
            style: context.toneSheetTitle,
          ),
          const SizedBox(height: 8),
          Text(
            status.detail,
            textAlign: TextAlign.center,
            style: context.toneBody,
          ),
          if (status.actionError != null) ...[
            const SizedBox(height: 12),
            ToneBanner(
              role: ToneRole.rose,
              icon: 'circle-alert',
              title: status.actionError!,
            ),
          ],
          const SizedBox(height: 20),
          ToneProgressBar(
            value: fraction.clamp(0.0, 1.0),
            role: ToneRole.cloud,
          ),
          const SizedBox(height: 8),
          Text(
            'Step $current of ${stages.length}',
            style: context.toneCaption.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 18),
          ToneStageTimeline(
            stages: stages,
            current: current,
            role: ToneRole.cloud,
          ),
          const SizedBox(height: 24),
          if (onClose != null)
            Center(
              child: ToneButton(
                label: 'Cancel',
                kind: ToneButtonKind.quiet,
                onPressed: onClose,
              ),
            ),
        ],
      ),
    );
  }

  Widget _bucketContent(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ToneSteps(count: 7, active: 3, role: ToneRole.cloud),
        const SizedBox(height: 24),
        const Center(
          child: ToneIllustration(ToneIllustrationSubject.connect, size: 180),
        ),
        const SizedBox(height: 20),
        Text(
          'Select R2 Bucket',
          textAlign: TextAlign.center,
          style: context.toneSheetTitle,
        ),
        const SizedBox(height: 8),
        Text(
          'Choose the bucket to use as the backup destination.',
          textAlign: TextAlign.center,
          style: context.toneBody,
        ),
        if (status.actionError != null) ...[
          const SizedBox(height: 12),
          ToneBanner(
            role: ToneRole.rose,
            icon: 'circle-alert',
            title: status.actionError!,
          ),
        ],
        const SizedBox(height: 28),
        ToneGroup(
          children: [
            for (final bucket in buckets)
              ToneListRow(
                title: bucket.bucketName,
                subtitle: 'account ${bucket.accountId}',
                leading: const ToneTile(icon: 'folder', role: ToneRole.cloud),
                trailingChevron: false,
                onTap: onSelectBucket == null
                    ? null
                    : () => onSelectBucket!(bucket.bucketName),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (onClose != null)
          Center(
            child: ToneButton(
              label: 'Cancel',
              kind: ToneButtonKind.quiet,
              onPressed: onClose,
            ),
          ),
      ],
    );
  }

  Widget _errorContent(BuildContext context) {
    final friendlyMessage = uiErrorMessage(
      error!,
      fallback: 'The provider did not accept the connection. Check the details and try again.',
    );
    final providerLabel = _connectProviderLabel(provider);
    final title = providerLabel == null
        ? "Couldn't connect"
        : "Couldn't connect to $providerLabel";
    return AccessibleStatus(
      message: '$title. $friendlyMessage',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.error, size: 220),
          ),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: context.toneSheetTitle,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            friendlyMessage,
            textAlign: TextAlign.center,
            style: context.toneBody,
          ),
          const SizedBox(height: 8),
          Text(
            'Nothing was saved or changed. Your details are kept, so you can try again.',
            textAlign: TextAlign.center,
            style: context.toneCaption.copyWith(fontSize: 12),
          ),
          const SizedBox(height: 20),
          if (onRetry != null) ...[
            ToneButton(
              label: 'Try again',
              icon: 'refresh-cw',
              expand: true,
              onPressed: onRetry,
            ),
            const SizedBox(height: 8),
          ],
          if (onUseThisDevice != null) ...[
            ToneButton(
              label: 'Use this device instead',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: onUseThisDevice,
            ),
            const SizedBox(height: 8),
          ],
          if (onClose != null) ...[
            ToneButton(
              label: 'Close',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: onClose,
            ),
            const SizedBox(height: 8),
          ],
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              title: Text(
                'Details',
                style: context.toneCaption.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 4, bottom: 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  error.toString(),
                  style: context.toneCaption.copyWith(
                    fontFamily: 'JetBrains Mono',
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

List<String> _connectStagesFor(String provider) {
  if (provider == 'cloudflare') {
    return const [
      'Read cloud account',
      'Choose or confirm the destination bucket',
      'Create cloud credentials',
      'Build the remote configuration',
      'Connect the cloud backend',
      'Create the encrypted backup',
      'Save the backup location',
    ];
  }
  return const [
    'Open the provider authorization page',
    'Wait for browser sign-in to finish',
    'Exchange the authorization for credentials',
    'Load provider-specific cloud details',
    'Build the remote configuration',
    'Connect to cloud & verify access',
    'Choose a folder on the cloud storage',
    'Create the encrypted backup',
    'Save the backup location',
  ];
}

String? _connectProviderLabel(String provider) {
  return switch (provider) {
    'google' => 'Google Drive',
    'onedrive' => 'Microsoft OneDrive',
    'dropbox' => 'Dropbox',
    'cloudflare' => 'Cloudflare R2',
    's3' => 'S3-compatible storage',
    'b2' => 'Backblaze B2',
    'sftp' => 'SFTP',
    'smb' => 'SMB',
    'webdav' => 'WebDAV',
    _ => null,
  };
}
