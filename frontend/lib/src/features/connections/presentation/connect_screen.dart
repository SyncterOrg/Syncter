import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../auth/data/sync_client_service.dart';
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

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          uiErrorMessage(
            error,
            fallback: 'Could not start the connection. Check the details and try again.',
          ),
        ),
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () {
            final attempt = _lastAttempt;
            if (attempt != null) {
              _showProviderSheet(attempt.provider, initialAttempt: attempt);
            }
          },
        ),
      ),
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
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    uiErrorMessage(
                      error,
                      fallback: 'Could not reconnect. Please try again.',
                    ),
                  ),
                ),
              );
            }),
      );
    }
  }

  void _closeError() {
    ref.read(connectControllerProvider.notifier).cancel();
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
      body: Stack(
        children: [
          ModalBackground(modalActive: modalActive, child: _buildBody(context)),
          if (modalActive)
            Positioned.fill(
              child: AccessibleModal(
                label: 'Connect storage provider',
                child: _ConnectOverlay(
                  status: status,
                  error: connectState.error,
                  provider: _lastAttempt?.provider ?? status.provider,
                  buckets: step == ConnectStep.selectBucket
                      ? ref
                            .read(connectControllerProvider.notifier)
                            .pendingBuckets
                      : const <({String accountId, String bucketName})>[],
                  onSelectBucket: step == ConnectStep.selectBucket
                      ? (bucket) => ref
                            .read(connectControllerProvider.notifier)
                            .selectR2Bucket(bucket)
                      : null,
                  onRetry:
                      _lastAttempt != null ||
                          widget.reconnectConnectionId != null
                      ? _retryConnect
                      : null,
                  onUseThisDevice:
                      widget.reconnectConnectionId == null &&
                          RepositoryCapabilities.canCreateLocalRepository
                      ? _openLocalSetup
                      : null,
                  onClose: _closeError,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Use cloud storage',
            subtitle: 'Connect a provider you already use.',
            onBack: () => Navigator.maybePop(context),
          ),
          const SizedBox(height: 36),
          const QuietSectionLabel('Cloud'),
          _providerRow(
            provider: 'google',
            title: 'Google Drive',
            leading: const ProviderBrand('google-drive'),
          ),
          _providerRow(
            provider: 'onedrive',
            title: 'OneDrive',
            leading: const ProviderBrand('onedrive'),
          ),
          _providerRow(
            provider: 'dropbox',
            title: 'Dropbox',
            leading: const ProviderBrand('dropbox'),
          ),
          const SizedBox(height: 28),
          const QuietSectionLabel('Object storage'),
          _providerRow(
            provider: 'cloudflare',
            title: 'Cloudflare R2',
            leading: const ProviderBrand(
              'cloudflare',
              color: Color(0xFFF38020),
            ),
          ),
          _providerRow(
            provider: 'b2',
            title: 'Backblaze B2',
            leading: const ProviderBrand('backblaze', color: Color(0xFFE21E29)),
          ),
          _providerRow(
            provider: 's3',
            title: 'S3 compatible',
            leading: const ProviderBrand('s3'),
          ),
          const SizedBox(height: 28),
          const QuietSectionLabel('Self-hosted'),
          _providerRow(
            provider: 'sftp',
            title: 'SFTP',
            leading: const RoleIcon(QuietRole.sftp),
          ),
          _providerRow(
            provider: 'smb',
            title: 'SMB',
            leading: const RoleIcon(QuietRole.smb),
          ),
          _providerRow(
            provider: 'webdav',
            title: 'WebDAV',
            leading: const RoleIcon(QuietRole.webdav),
          ),
        ],
      ),
    );
  }

  Widget _providerRow({
    required String provider,
    required String title,
    required Widget leading,
  }) {
    return QuietRow(
      key: AppTestKeys.provider(provider),
      title: title,
      leading: leading,
      onTap: () => _showProviderSheet(provider),
    );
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

// ── Provider sheet ───────────────────────────────────────────────────────────

class _ProviderSheet extends StatefulWidget {
  final String provider;
  final bool isCloudflareGuided;
  final WidgetRef ref;
  final _ProviderAttempt? initialAttempt;
  final ValueChanged<_ProviderAttempt>? onAttempt;
  final ValueChanged<Object>? onStartFailed;

  const _ProviderSheet({
    required this.provider,
    required this.isCloudflareGuided,
    required this.ref,
    this.initialAttempt,
    this.onAttempt,
    this.onStartFailed,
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
    final quiet = context;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: quiet.quietHair,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(_sheetTitle(), style: quiet.quietTitle.copyWith(fontSize: 18)),
            const SizedBox(height: 24),
            if (_isOAuthProvider) ...[
              const QuietSectionLabel('OAuth app'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _useCustomProviderCredentials
                    ? 'custom'
                    : 'server',
                isExpanded: true,
                decoration: const InputDecoration(),
                items: const [
                  DropdownMenuItem(
                    value: 'server',
                    child: Text('Server-managed app'),
                  ),
                  DropdownMenuItem(
                    value: 'custom',
                    child: Text('Custom OAuth app'),
                  ),
                ],
                onChanged: _isLoading
                    ? null
                    : (value) => setState(() {
                        _useCustomProviderCredentials = value == 'custom';
                      }),
              ),
              if (_useCustomProviderCredentials) ...[
                const SizedBox(height: 20),
                _field(
                  _customClientIdCtrl,
                  'Custom OAuth client ID',
                  hint: 'Paste the client ID',
                ),
                const SizedBox(height: 20),
                _field(
                  _customClientSecretCtrl,
                  'Custom OAuth client secret',
                  hint: 'Paste the client secret',
                  obscure: true,
                ),
              ],
              const SizedBox(height: 24),
            ],
            if (widget.isCloudflareGuided) ...[
              const QuietSectionLabel('Cloudflare'),
              const SizedBox(height: 8),
              _field(
                _cfApiTokenCtrl,
                'API token',
                hint: 'Paste your API token',
                helper:
                    'Create at dash.cloudflare.com → My Profile → API Tokens',
              ),
              const SizedBox(height: 24),
            ],
            if (_isStaticProvider) ...[
              const QuietSectionLabel('Storage details'),
              const SizedBox(height: 8),
              ..._buildStaticFields(),
              const SizedBox(height: 24),
            ],
            QuietPrimaryButton(
              key: AppTestKeys.connectionSubmit,
              label: widget.isCloudflareGuided
                  ? 'Fetch buckets'
                  : _isStaticProvider
                  ? 'Save connection'
                  : 'Sign in',
              busy: _isLoading,
              onPressed: _onConnect,
            ),
          ],
        ),
      ),
    );
  }

  Widget _labelled(String label, Widget field) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [QuietFieldLabel(label), const SizedBox(height: 8), field],
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    Key? key,
    String? hint,
    bool obscure = false,
    String? helper,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuietFieldLabel(label),
        const SizedBox(height: 8),
        TextField(
          key: key,
          controller: ctrl,
          obscureText: obscure,
          keyboardType: keyboardType,
          decoration: InputDecoration(
            hintText: hint,
            helperText: helper,
            helperMaxLines: 2,
          ),
        ),
      ],
    );
  }

  List<Widget> _buildStaticFields() {
    final fields = <Widget>[];
    void addField(
      TextEditingController controller,
      String name,
      String label, {
      String? hint,
      bool obscure = false,
      String? helper,
      TextInputType? keyboardType,
    }) {
      if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
      fields.add(
        _field(
          controller,
          label,
          key: AppTestKeys.connectionField(name),
          hint: hint,
          obscure: obscure,
          helper: helper,
          keyboardType: keyboardType,
        ),
      );
    }

    void addDropdown(String label, Widget dropdown) {
      if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
      fields.add(_labelled(label, dropdown));
    }

    switch (widget.provider) {
      case 's3':
        addDropdown(
          'S3 provider',
          DropdownButtonFormField<String>(
            key: AppTestKeys.connectionField('s3-provider'),
            initialValue: _s3Provider,
            decoration: const InputDecoration(),
            items: const [
              DropdownMenuItem(value: 'AWS', child: Text('Amazon S3')),
              DropdownMenuItem(value: 'Minio', child: Text('MinIO')),
              DropdownMenuItem(value: 'Ceph', child: Text('Ceph')),
              DropdownMenuItem(value: 'Wasabi', child: Text('Wasabi')),
              DropdownMenuItem(value: 'Other', child: Text('Other compatible')),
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
        addField(_accessKeyCtrl, 'access-key', 'Access key ID');
        addField(
          _secretKeyCtrl,
          'secret-key',
          'Secret access key',
          obscure: true,
        );
        break;
      case 'b2':
        addField(_accountCtrl, 'account', 'Application key ID');
        addField(_b2KeyCtrl, 'key', 'Application key', obscure: true);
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
          obscure: true,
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
          obscure: true,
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
          obscure: true,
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
        addDropdown(
          'WebDAV vendor',
          DropdownButtonFormField<String>(
            key: AppTestKeys.connectionField('webdav-vendor'),
            initialValue: _webdavVendor,
            decoration: const InputDecoration(),
            items: const [
              DropdownMenuItem(value: 'other', child: Text('Generic')),
              DropdownMenuItem(value: 'nextcloud', child: Text('Nextcloud')),
              DropdownMenuItem(value: 'owncloud', child: Text('ownCloud')),
              DropdownMenuItem(value: 'rclone', child: Text('rclone server')),
              DropdownMenuItem(value: 'sharepoint', child: Text('SharePoint')),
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
          obscure: true,
        );
        break;
    }
    return fields;
  }

  String _sheetTitle() {
    switch (widget.provider) {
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

  Future<void> _onConnect() async {
    final apiToken = _cfApiTokenCtrl.text.trim();
    final customClientId = _customClientIdCtrl.text.trim();
    final customClientSecret = _customClientSecretCtrl.text.trim();

    if (widget.isCloudflareGuided) {
      if (apiToken.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloudflare API Token is required')),
        );
        return;
      }
    }

    if (_useCustomProviderCredentials &&
        customClientSecret.isNotEmpty &&
        customClientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Client ID is required when saving a custom OAuth app'),
        ),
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

      Navigator.pop(context);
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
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
    final cs = Theme.of(context).colorScheme;
    final step = status.step;

    if (error != null) {
      final friendlyMessage = uiErrorMessage(
        error!,
        fallback: 'The provider did not accept the connection. Check the details and try again.',
      );
      final providerLabel = _connectProviderLabel(provider);
      final title = providerLabel == null
          ? "Couldn't connect"
          : "Couldn't connect to $providerLabel";

      return Container(
        color: cs.surface.withValues(alpha: 0.95),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: AccessibleStatus(
              message: '$title. $friendlyMessage',
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_off_rounded, size: 44, color: cs.error),
                    const SizedBox(height: 16),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      friendlyMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: cs.onSurface.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Nothing was saved or changed. Your details are kept, so you can try again.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (onRetry != null || onUseThisDevice != null)
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          if (onRetry != null)
                            FilledButton.icon(
                              onPressed: onRetry,
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text('Try again'),
                            ),
                          if (onUseThisDevice != null)
                            OutlinedButton.icon(
                              onPressed: onUseThisDevice,
                              icon: const Icon(Icons.devices_rounded, size: 18),
                              label: const Text('Use this device instead'),
                            ),
                        ],
                      ),
                    if (onClose != null) ...[
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: onClose,
                        child: const Text('Close'),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Theme(
                      data: Theme.of(context)
                          .copyWith(dividerColor: Colors.transparent),
                      child: ExpansionTile(
                        title: Text(
                          'Details',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface.withValues(alpha: 0.55),
                          ),
                        ),
                        tilePadding: EdgeInsets.zero,
                        childrenPadding: const EdgeInsets.only(
                          top: 4,
                          bottom: 8,
                        ),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            error.toString(),
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              color: cs.onSurface.withValues(alpha: 0.55),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      color: cs.surface.withValues(alpha: 0.95),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: AccessibleStatus(
            message: '${status.title}. ${status.detail}',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status.isBusy)
                  const SizedBox(
                    width: 40,
                    height: 40,
                    child: CircularProgressIndicator(),
                  )
                else ...[
                  Icon(_stepIcon(step), size: 48, color: cs.primary),
                  const SizedBox(height: 16),
                  Text(
                    'Step ${status.currentStage}/${status.totalStages}',
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  status.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  status.detail,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurface.withValues(alpha: 0.65),
                  ),
                ),
                if (step == ConnectStep.selectBucket && buckets.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final bucket in buckets)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: onSelectBucket == null
                                    ? null
                                    : () => onSelectBucket!(bucket.bucketName),
                                icon: const Icon(
                                  Icons.storage_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  bucket.bucketName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (status.actionError != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      status.actionError!,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _stepIcon(ConnectStep step) {
    switch (step) {
      case ConnectStep.exchangingToken:
        return Icons.swap_horiz_rounded;
      case ConnectStep.fetchingCloudMetadata:
        return Icons.search_rounded;
      case ConnectStep.creatingRemoteConfig:
        return Icons.settings_rounded;
      case ConnectStep.selectBucket:
        return Icons.storage_rounded;
      case ConnectStep.savingConnection:
        return Icons.save_rounded;
      case ConnectStep.done:
        return Icons.check_circle_rounded;
      default:
        return Icons.link_rounded;
    }
  }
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
