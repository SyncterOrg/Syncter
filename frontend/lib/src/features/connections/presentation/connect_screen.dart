import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/login_screen.dart';
import '../../setup/presentation/brand_icons.dart';
import '../../setup/presentation/repository_create_screen.dart';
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

  void _showProviderSheet(String provider) {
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
      ),
    );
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

      final connectionId = next.value?.resultConnectionId;
      final navigator = Navigator.of(context, rootNavigator: true);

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
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          title: const Text(
            'Connect',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          actions: [
            IconButton(
              key: AppTestKeys.account,
              tooltip: ref.watch(authControllerProvider).value == null
                  ? 'Login or sign up'
                  : 'Account connected',
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const LoginScreen())),
              icon: Icon(
                ref.watch(authControllerProvider).value == null
                    ? Icons.person_outline_rounded
                    : Icons.account_circle_rounded,
              ),
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: _ProviderGrid(onConnect: _showProviderSheet),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ],
    );
  }
}

// ── Provider grid ────────────────────────────────────────────────────────────

class _ProviderGrid extends StatelessWidget {
  final void Function(String provider) onConnect;

  const _ProviderGrid({required this.onConnect});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildGroup(
          context,
          icon: Icons.cloud_done_rounded,
          title: 'Cloud Accounts',
          cards: [
            _ProviderCard(
              key: AppTestKeys.provider('google'),
              title: 'Google Drive',
              subtitle: 'Browser sign-in',
              badge: 'OAuth',
              cta: 'Sign in',
              onTap: () => onConnect('google'),
              leading: GoogleDriveIcon(size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('onedrive'),
              title: 'Microsoft OneDrive',
              subtitle: 'Microsoft account auth',
              badge: 'OAuth',
              cta: 'Sign in',
              onTap: () => onConnect('onedrive'),
              leading: OneDriveIcon(size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('dropbox'),
              title: 'Dropbox',
              subtitle: 'Dropbox OAuth',
              badge: 'OAuth',
              cta: 'Sign in',
              onTap: () => onConnect('dropbox'),
              leading: Icon(Icons.inventory_2_rounded, size: 28),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildGroup(
          context,
          icon: Icons.storage_rounded,
          title: 'Object Storage',
          cards: [
            _ProviderCard(
              key: AppTestKeys.provider('cloudflare'),
              title: 'Cloudflare R2',
              subtitle: 'Guided bucket flow',
              badge: 'Guided',
              cta: 'Open flow',
              onTap: () => onConnect('cloudflare'),
              leading: Icon(Icons.storage_rounded, size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('b2'),
              title: 'Backblaze B2',
              subtitle: 'API key setup',
              badge: 'Keys',
              cta: 'Open form',
              onTap: () => onConnect('b2'),
              leading: Icon(Icons.cloud_outlined, size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('s3'),
              title: 'S3 Compatible',
              subtitle: 'AWS or compatible endpoint',
              badge: 'Keys',
              cta: 'Open form',
              onTap: () => onConnect('s3'),
              leading: Icon(Icons.dns_outlined, size: 28),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildGroup(
          context,
          icon: Icons.apartment_rounded,
          title: 'Self-Hosted',
          cards: [
            _ProviderCard(
              key: AppTestKeys.provider('sftp'),
              title: 'SFTP',
              subtitle: 'SSH-backed remote',
              badge: 'Manual',
              cta: 'Open form',
              onTap: () => onConnect('sftp'),
              leading: Icon(Icons.computer_rounded, size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('smb'),
              title: 'SMB / CIFS',
              subtitle: 'Network share',
              badge: 'Manual',
              cta: 'Open form',
              onTap: () => onConnect('smb'),
              leading: Icon(Icons.lan_rounded, size: 28),
            ),
            _ProviderCard(
              key: AppTestKeys.provider('webdav'),
              title: 'WebDAV',
              subtitle: 'Nextcloud, SharePoint',
              badge: 'Manual',
              cta: 'Open form',
              onTap: () => onConnect('webdav'),
              leading: Icon(Icons.web_rounded, size: 28),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildGroup(
    BuildContext context, {
    required IconData icon,
    required String title,
    required List<Widget> cards,
  }) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: cs.primary.withValues(
                  alpha: appTheme.iconContainerOpacity,
                ),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 14, color: cs.primary),
            ),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: cards),
      ],
    );
  }
}

// ── Provider card ────────────────────────────────────────────────────────────

class _ProviderCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String badge;
  final String cta;
  final VoidCallback onTap;
  final Widget leading;

  const _ProviderCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.cta,
    required this.onTap,
    required this.leading,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return SizedBox(
      width: 200,
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(appTheme.cardRadius),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    leading,
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface.withValues(alpha: appTheme.mutedMedium),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      cta,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: cs.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Provider sheet ───────────────────────────────────────────────────────────

class _ProviderSheet extends StatefulWidget {
  final String provider;
  final bool isCloudflareGuided;
  final WidgetRef ref;

  const _ProviderSheet({
    required this.provider,
    required this.isCloudflareGuided,
    required this.ref,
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 24,
        right: 24,
        top: 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              _sheetTitle(),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),

            if (_isOAuthProvider) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'OAuth app',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ChoiceChip(
                    label: const Text('Server-managed'),
                    selected: !_useCustomProviderCredentials,
                    onSelected: _isLoading
                        ? null
                        : (_) => setState(() {
                            _useCustomProviderCredentials = false;
                          }),
                  ),
                  ChoiceChip(
                    label: const Text('Custom app'),
                    selected: _useCustomProviderCredentials,
                    onSelected: _isLoading
                        ? null
                        : (_) => setState(() {
                            _useCustomProviderCredentials = true;
                          }),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Text(
                  _useCustomProviderCredentials
                      ? 'Use your own OAuth app registration.'
                      : 'Use the sync backend to handle OAuth with the server-managed app.',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.75),
                  ),
                ),
              ),
              if (_useCustomProviderCredentials) ...[
                const SizedBox(height: 12),
                _field(
                  _customClientIdCtrl,
                  'Custom OAuth Client ID',
                  hint: 'Paste the client ID',
                ),
                const SizedBox(height: 12),
                _field(
                  _customClientSecretCtrl,
                  'Custom OAuth Client Secret',
                  hint: 'Paste the client secret',
                ),
              ],
              const SizedBox(height: 16),
            ],

            if (widget.isCloudflareGuided) ...[
              _field(
                _cfApiTokenCtrl,
                'Cloudflare API Token',
                hint: 'Paste your API token',
                helper:
                    'Create at dash.cloudflare.com → My Profile → API Tokens',
              ),
              const SizedBox(height: 12),
            ],

            if (_isStaticProvider) ...[
              ..._buildStaticFields(),
              const SizedBox(height: 12),
            ],

            const SizedBox(height: 24),
            FilledButton(
              key: AppTestKeys.connectionSubmit,
              onPressed: _isLoading ? null : _onConnect,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isLoading
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cs.onPrimary,
                      ),
                    )
                  : Text(
                      widget.isCloudflareGuided
                          ? 'Fetch Buckets'
                          : _isStaticProvider
                          ? 'Save connection'
                          : 'Sign in',
                    ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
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
    return TextField(
      key: key,
      controller: ctrl,
      obscureText: obscure,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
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
      if (fields.isNotEmpty) fields.add(const SizedBox(height: 12));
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

    switch (widget.provider) {
      case 's3':
        fields.add(
          DropdownButtonFormField<String>(
            key: AppTestKeys.connectionField('s3-provider'),
            initialValue: _s3Provider,
            decoration: const InputDecoration(labelText: 'S3 provider'),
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
        fields.add(const SizedBox(height: 12));
        fields.add(
          DropdownButtonFormField<String>(
            key: AppTestKeys.connectionField('webdav-vendor'),
            initialValue: _webdavVendor,
            decoration: const InputDecoration(labelText: 'WebDAV vendor'),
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

      Navigator.pop(context);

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
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
    }
  }
}

// ── OAuth overlay ────────────────────────────────────────────────────────────

class _ConnectOverlay extends ConsumerWidget {
  final ConnectProgressState status;
  final Object? error;

  const _ConnectOverlay({required this.status, required this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final step = status.step;

    if (error != null) {
      return Container(
        color: cs.surface.withValues(alpha: 0.95),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: AccessibleStatus(
              message: 'Connection failed. ${uiErrorMessage(error!)}',
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
                  const SizedBox(height: 16),
                  Text(
                    'Connection failed',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: cs.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    uiErrorMessage(error!),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: () {
                      ref.read(connectControllerProvider.notifier).cancel();
                    },
                    child: const Text('Go back'),
                  ),
                ],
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
