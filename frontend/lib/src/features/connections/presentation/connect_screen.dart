import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../auth/data/sync_client_service.dart';
import '../../setup/presentation/brand_icons.dart';
import '../../setup/presentation/repository_create_screen.dart';
import '../application/connect_controller.dart';
import '../data/connection_service.dart';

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

      Future.delayed(const Duration(milliseconds: 700), () {
        if (!mounted) return;
        ref.read(connectControllerProvider.notifier).cancel();

        if (widget.reconnectConnectionId != null) {
          navigator.pop();
          return;
        }

        if (connectionId != null) {
          ref.read(connectionServiceProvider).getConnection(connectionId).then((connection) {
            if (!mounted || connection == null) return;
            navigator.pushReplacement(
              MaterialPageRoute(
                builder: (_) => RepositoryCreateScreen(connection: connection),
              ),
            );
          });
        }
      });
    });

    final connectState = ref.watch(connectControllerProvider);
    final status = connectState.value ?? const ConnectProgressState.idle();
    final step = status.step;

    return Scaffold(
      body: Stack(
        children: [
          _buildBody(context),
          if (step != ConnectStep.idle || connectState.hasError)
            Positioned.fill(
              child: _ConnectOverlay(status: status, error: connectState.error),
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
              title: 'Google Drive',
              subtitle: 'Browser sign-in',
              badge: 'OAuth',
              cta: 'Sign in',
              onTap: () => onConnect('google'),
              leading: GoogleDriveIcon(size: 28),
            ),
            _ProviderCard(
              title: 'Microsoft OneDrive',
              subtitle: 'Microsoft account auth',
              badge: 'OAuth',
              cta: 'Sign in',
              onTap: () => onConnect('onedrive'),
              leading: OneDriveIcon(size: 28),
            ),
            _ProviderCard(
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
              title: 'Cloudflare R2',
              subtitle: 'Guided bucket flow',
              badge: 'Guided',
              cta: 'Open flow',
              onTap: () => onConnect('cloudflare'),
              leading: Icon(Icons.storage_rounded, size: 28),
            ),
            _ProviderCard(
              title: 'Backblaze B2',
              subtitle: 'API key setup',
              badge: 'Keys',
              cta: 'Open form',
              onTap: () => onConnect('b2'),
              leading: Icon(Icons.cloud_outlined, size: 28),
            ),
            _ProviderCard(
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
              title: 'SFTP',
              subtitle: 'SSH-backed remote',
              badge: 'Manual',
              cta: 'Open form',
              onTap: () => onConnect('sftp'),
              leading: Icon(Icons.computer_rounded, size: 28),
            ),
            _ProviderCard(
              title: 'SMB / CIFS',
              subtitle: 'Network share',
              badge: 'Manual',
              cta: 'Open form',
              onTap: () => onConnect('smb'),
              leading: Icon(Icons.lan_rounded, size: 28),
            ),
            _ProviderCard(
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
                color: cs.primary.withValues(alpha: appTheme.iconContainerOpacity),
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
                    Icon(Icons.arrow_forward_rounded, size: 14, color: cs.primary),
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

  bool _isLoading = false;
  bool _useCustomProviderCredentials = false;

  @override
  void dispose() {
    _cfApiTokenCtrl.dispose();
    _customClientIdCtrl.dispose();
    _customClientSecretCtrl.dispose();
    super.dispose();
  }

  bool get _isOAuthProvider =>
      widget.provider == 'google' ||
      widget.provider == 'onedrive' ||
      widget.provider == 'dropbox';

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

            const SizedBox(height: 24),
            FilledButton(
              onPressed: _isLoading ? null : _onConnect,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      widget.isCloudflareGuided
                          ? 'Fetch Buckets'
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
    String? hint,
    bool obscure = false,
    String? helper,
  }) {
    return TextField(
      controller: ctrl,
      obscureText: obscure,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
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
      } else {
        await notifier.startOAuth(
          provider: widget.provider,
          useCustomProviderCredentials: _useCustomProviderCredentials,
          clientIdHint: customClientId.isNotEmpty ? customClientId : null,
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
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
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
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
                  error.toString(),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurface.withValues(alpha: 0.7)),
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
      );
    }

    return Container(
      color: cs.surface.withValues(alpha: 0.95),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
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
                Icon(
                  _stepIcon(step),
                  size: 48,
                  color: cs.primary,
                ),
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
