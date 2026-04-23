import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../dashboard/presentation/dashboard_screen.dart';
import 'package:uuid/uuid.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../../core/ffi/repository.dart';
import '../application/oauth_controller.dart';

// ── Root screen ───────────────────────────────────────────────────────────────

class SetupScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? reconnectRepository;
  final String? reconnectPassword;

  const SetupScreen({
    super.key,
    this.reconnectRepository,
    this.reconnectPassword,
  });

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  String? _activeMode; // null | 'create' | 'connect'
  bool _handledOAuthCompletion = false;
  bool _startedReconnect = false;

  @override
  void initState() {
    super.initState();
    final reconnectRepository = widget.reconnectRepository;
    if (reconnectRepository == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startedReconnect) {
        return;
      }
      _startedReconnect = true;
      unawaited(
        ref
            .read(oAuthControllerProvider.notifier)
            .startReconnect(
              repository: reconnectRepository,
              password:
                  widget.reconnectPassword ?? reconnectRepository.password,
            ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<OAuthProgressState>>(oAuthControllerProvider, (
      previous,
      next,
    ) {
      final step = next.value?.step ?? OAuthStep.idle;

      if (step != OAuthStep.done) {
        _handledOAuthCompletion = false;
        return;
      }
      if (_handledOAuthCompletion) {
        return;
      }
      _handledOAuthCompletion = true;
      final navigator = Navigator.of(context, rootNavigator: true);

      Future.delayed(const Duration(milliseconds: 700), () {
        if (!mounted) {
          return;
        }
        ref.read(oAuthControllerProvider.notifier).cancel();
        final reconnectRepository = widget.reconnectRepository;
        if (reconnectRepository != null) {
          final repositoryConfigService = ref.read(
            repositoryConfigServiceProvider,
          );
          Future<void>(() async {
            final updated =
                await repositoryConfigService.getRepository(
                  reconnectRepository.id,
                ) ??
                reconnectRepository;
            if (!mounted) {
              return;
            }
            navigator.pop(updated);
          });
          return;
        }
        navigator.pushReplacement(
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
        );
      });
    });

    final AsyncValue<OAuthProgressState> oauthState = ref.watch(
      oAuthControllerProvider,
    );
    final OAuthProgressState status =
        oauthState.value ?? const OAuthProgressState.idle();
    final step = status.step;

    return Scaffold(
      body: Stack(
        children: [
          _buildBody(context),
          if (step != OAuthStep.idle)
            _OAuthOverlay(status: status, error: oauthState.error),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return CustomScrollView(
      slivers: [
        // ── Hero ──────────────────────────────────────────────────────────
        SliverAppBar(
          expandedHeight: 160,
          pinned: true,
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          flexibleSpace: FlexibleSpaceBar(
            background: _HeroHeader(),
            collapseMode: CollapseMode.parallax,
          ),
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  gradient: appTheme.heroGradient,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(
                  Icons.backup_rounded,
                  color: cs.onPrimary,
                  size: 16,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Restic Client',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ],
          ),
        ),

        // ── Cloud providers ────────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 14),
            child: _SectionLabel(
              icon: Icons.bolt_rounded,
              label: 'Quick Connect',
              description: 'One-click cloud storage setup',
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              _ProviderCard(
                icon: Icons.drive_file_rename_outline_rounded,
                iconColor: const Color(0xFF4285F4),
                gradientColors: const [Color(0xFF4285F4), Color(0xFF34A853)],
                title: 'Google Drive',
                subtitle: 'Sign in with your Google account',
                onConnect: () => _showProviderSheet(context, ref, 'google'),
              ),
              const SizedBox(height: 10),
              _ProviderCard(
                icon: Icons.cloud_queue_rounded,
                iconColor: const Color(0xFF0078D4),
                gradientColors: const [Color(0xFF0078D4), Color(0xFF00BCF2)],
                title: 'Microsoft OneDrive',
                subtitle: 'Sign in with your Microsoft account',
                onConnect: () => _showProviderSheet(context, ref, 'onedrive'),
              ),
              const SizedBox(height: 10),
              _ProviderCard(
                icon: Icons.storage_rounded,
                iconColor: const Color(0xFFF6821F),
                gradientColors: const [Color(0xFFF6821F), Color(0xFFFF6B35)],
                title: 'Cloudflare R2',
                subtitle: 'S3-compatible object storage',
                onConnect: () => _showProviderSheet(context, ref, 'cloudflare'),
              ),
              const SizedBox(height: 10),
              _ProviderCard(
                icon: Icons.cloud_circle_outlined,
                iconColor: const Color(0xFF5AC8FA), // iOS Blue
                gradientColors: const [Color(0xFF8E8E93), Color(0xFF5AC8FA)],
                title: 'iCloud Drive',
                subtitle: 'Connect via Apple ID (Requires 2FA)',
                onConnect: () => _showProviderSheet(context, ref, 'icloud'),
              ),
            ]),
          ),
        ),

        // ── Manual setup ───────────────────────────────────────────────────
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 14),
            child: _SectionLabel(
              icon: Icons.tune_rounded,
              label: 'Manual Setup',
              description: 'Local path, S3, Backblaze B2',
            ),
          ),
        ),

        // Mode selector cards
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: _ModeCard(
                    icon: Icons.add_circle_rounded,
                    iconColor: const Color(0xFF22C55E),
                    title: 'Create New',
                    subtitle: 'Initialise a fresh repository',
                    isSelected: _activeMode == 'create',
                    onTap: () => setState(() {
                      _activeMode = _activeMode == 'create' ? null : 'create';
                    }),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ModeCard(
                    icon: Icons.link_rounded,
                    iconColor: cs.primary,
                    title: 'Connect',
                    subtitle: 'Link existing repository',
                    isSelected: _activeMode == 'connect',
                    onTap: () => setState(() {
                      _activeMode = _activeMode == 'connect' ? null : 'connect';
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Inline form (animated open/close)
        SliverToBoxAdapter(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOut,
            child: _activeMode == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                    child: _ManualForm(
                      key: ValueKey(_activeMode),
                      isCreate: _activeMode == 'create',
                      ref: ref,
                      onDone: () => setState(() => _activeMode = null),
                    ),
                  ),
          ),
        ),

        const SliverToBoxAdapter(child: SizedBox(height: 48)),
      ],
    );
  }
}

// ── Hero header ───────────────────────────────────────────────────────────────

class _HeroHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      decoration: BoxDecoration(gradient: appTheme.heroGradient),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: appTheme.heroGradient,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: cs.primary.withValues(alpha: 0.3),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.backup_rounded,
                  color: cs.onPrimary,
                  size: 30,
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'Restic Client',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.4,
                    ),
                  ),
                  Text(
                    'Encrypted backups, anywhere',
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.55),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;

  const _SectionLabel({
    required this.icon,
    required this.label,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: appTheme.iconContainerOpacity),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 15, color: cs.primary),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            Text(
              description,
              style: TextStyle(
                color: cs.onSurface.withValues(alpha: 0.5),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── Provider card ─────────────────────────────────────────────────────────────

class _ProviderCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final List<Color> gradientColors;
  final String title;
  final String subtitle;
  final VoidCallback onConnect;

  const _ProviderCard({
    required this.icon,
    required this.iconColor,
    required this.gradientColors,
    required this.title,
    required this.subtitle,
    required this.onConnect,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onConnect,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: cs.outlineVariant),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: iconColor.withValues(
                    alpha: appTheme.iconContainerOpacity,
                  ),
                  borderRadius: BorderRadius.circular(
                    appTheme.iconContainerRadius,
                  ),
                ),
                child: Icon(icon, color: iconColor, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: cs.onSurface.withValues(alpha: 0.55),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: cs.onSurface.withValues(alpha: 0.35),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Mode card ─────────────────────────────────────────────────────────────────

class _ModeCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _ModeCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected
              ? iconColor
              : cs.outlineVariant.withValues(alpha: appTheme.borderOpacity),
          width: isSelected ? 2 : 1,
        ),
        color: isSelected
            ? iconColor.withValues(alpha: 0.08)
            : cs.surfaceContainer,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: iconColor.withValues(
                      alpha: appTheme.iconContainerOpacity,
                    ),
                    borderRadius: BorderRadius.circular(
                      appTheme.iconContainerRadius - 8,
                    ),
                  ),
                  child: Icon(icon, color: iconColor, size: 22),
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: cs.onSurface.withValues(alpha: 0.5),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Manual form (inline) ──────────────────────────────────────────────────────

class _ManualForm extends StatefulWidget {
  final bool isCreate;
  final WidgetRef ref;
  final VoidCallback onDone;

  const _ManualForm({
    super.key,
    required this.isCreate,
    required this.ref,
    required this.onDone,
  });

  @override
  State<_ManualForm> createState() => _ManualFormState();
}

class _ManualFormState extends State<_ManualForm> {
  final _pathCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  final _remoteCtrl = TextEditingController();
  String _repoType = 'local';
  bool _isLoading = false;
  bool _obscurePwd = true;
  bool _obscureConfirmPwd = true;
  bool _rememberPassword = true;

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    _remoteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final accentColor = widget.isCreate ? const Color(0xFF22C55E) : cs.primary;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
        color: cs.surfaceContainer,
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header row
          Row(
            children: [
              Icon(
                widget.isCreate ? Icons.add_circle_rounded : Icons.link_rounded,
                color: accentColor,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                widget.isCreate
                    ? 'Create New Repository'
                    : 'Connect Repository',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: widget.onDone,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Storage type
          SegmentedButton<String>(
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: accentColor.withValues(alpha: 0.12),
              selectedForegroundColor: accentColor,
            ),
            segments: const [
              ButtonSegment(
                value: 'local',
                label: Text('Local'),
                icon: Icon(Icons.folder_outlined, size: 16),
              ),
              ButtonSegment(
                value: 's3',
                label: Text('S3'),
                icon: Icon(Icons.cloud_outlined, size: 16),
              ),
              ButtonSegment(
                value: 'b2',
                label: Text('B2'),
                icon: Icon(Icons.cloud_circle_outlined, size: 16),
              ),
            ],
            selected: {_repoType},
            onSelectionChanged: (s) => setState(() => _repoType = s.first),
          ),
          const SizedBox(height: 14),

          // Remote name (non-local)
          if (_repoType != 'local') ...[
            _field(
              ctrl: _remoteCtrl,
              label: 'Rclone Remote Name',
              hint: 'e.g. myb2backup',
              icon: Icons.settings_ethernet_rounded,
            ),
            const SizedBox(height: 10),
          ],

          // Path
          _field(
            ctrl: _pathCtrl,
            label: _repoType == 'local' ? 'Local Path' : 'Bucket / Path',
            hint: _repoType == 'local'
                ? '/home/user/backups'
                : 'mybucket/restic-backups',
            icon: _repoType == 'local'
                ? Icons.folder_open_rounded
                : Icons.dns_rounded,
            onPickFolder: _repoType == 'local' ? _pickRepoFolder : null,
          ),

          // Creation note for local path (create mode)
          if (widget.isCreate && _repoType == 'local') ...[
            const SizedBox(height: 6),
            _buildCreationNote(context),
          ],
          const SizedBox(height: 10),

          // Password
          TextField(
            controller: _passwordCtrl,
            obscureText: _obscurePwd,
            decoration: InputDecoration(
              labelText: 'Repository Password',
              hintText: widget.isCreate
                  ? 'Choose a strong password'
                  : 'Enter password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePwd
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => _obscurePwd = !_obscurePwd),
              ),
              helperText: widget.isCreate
                  ? 'Store this safely — data is unrecoverable without it'
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: cs.surface,
            ),
          ),
          if (widget.isCreate) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _confirmPasswordCtrl,
              obscureText: _obscureConfirmPwd,
              decoration: InputDecoration(
                labelText: 'Confirm Password',
                hintText: 'Re-enter password',
                prefixIcon: const Icon(Icons.lock_reset_rounded),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureConfirmPwd
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscureConfirmPwd = !_obscureConfirmPwd),
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: cs.surface,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: appTheme.successSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: appTheme.success.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.save_rounded, size: 16, color: appTheme.success),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Password will be saved securely on this device',
                      style: TextStyle(
                        fontSize: 12,
                        color: appTheme.success.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: () =>
                  setState(() => _rememberPassword = !_rememberPassword),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Row(
                  children: [
                    Checkbox(
                      value: _rememberPassword,
                      activeColor: cs.primary,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) =>
                          setState(() => _rememberPassword = v ?? true),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Remember password',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Text(
                            _rememberPassword
                                ? 'Saved securely — no need to re-enter'
                                : 'You will be asked each time you back up',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),

          // Submit
          FilledButton.icon(
            onPressed: _isLoading ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: accentColor,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: _isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Icon(
                    widget.isCreate
                        ? Icons.rocket_launch_rounded
                        : Icons.link_rounded,
                  ),
            label: Text(
              widget.isCreate ? 'Initialize Repository' : 'Connect Repository',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCreationNote(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: appTheme.infoSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'A new folder with the repository name will be created at this location.',
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required TextEditingController ctrl,
    required String label,
    required String hint,
    required IconData icon,
    VoidCallback? onPickFolder,
  }) {
    final cs = Theme.of(context).colorScheme;
    if (onPickFolder != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onPickFolder,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                prefixIcon: Icon(icon),
                suffixIcon: const Icon(Icons.drive_folder_upload_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                filled: true,
                fillColor: cs.surface,
              ),
              child: Text(
                ctrl.text.trim().isEmpty ? hint : ctrl.text.trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ctrl.text.trim().isEmpty
                      ? cs.onSurface.withValues(alpha: 0.55)
                      : cs.onSurface,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: ctrl,
            decoration: InputDecoration(
              labelText: '$label (manual path)',
              hintText: hint,
              helperText:
                  'Tap the picker above to choose a folder, or type a path here.',
              prefixIcon: const Icon(Icons.edit_location_alt_rounded),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              filled: true,
              fillColor: cs.surface,
            ),
          ),
        ],
      );
    }

    return TextField(
      controller: ctrl,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
        fillColor: cs.surface,
      ),
    );
  }

  Future<void> _pickRepoFolder() async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select repository folder',
    );
    if (dir != null) {
      setState(() => _pathCtrl.text = dir);
    }
  }

  Future<void> _submit() async {
    final path = _pathCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final remoteName = _remoteCtrl.text.trim();

    if (path.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Path and password are required')),
      );
      return;
    }
    if (widget.isCreate) {
      final confirm = _confirmPasswordCtrl.text.trim();
      if (confirm.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please confirm your password')),
        );
        return;
      }
      if (password != confirm) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Passwords do not match')));
        return;
      }
    }
    if (_repoType != 'local' && remoteName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Remote name is required for cloud repos'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final effectiveRemote = _repoType == 'local' ? 'local' : remoteName;

      if (widget.isCreate) {
        await widget.ref
            .read(ffiRepositoryProvider)
            .initRepository(effectiveRemote, path, password);
      } else {
        await widget.ref
            .read(ffiRepositoryProvider)
            .connect(effectiveRemote, path);
        await widget.ref.read(ffiRepositoryProvider).check(password);
      }

      final repo = RepositoryConfig(
        id: const Uuid().v4(),
        name: path.split('/').last,
        path: path,
        password: (widget.isCreate || _rememberPassword) ? password : '',
        type: _repoType,
        remoteName: effectiveRemote,
      );

      await widget.ref
          .read(repositoryConfigServiceProvider)
          .addRepository(repo);

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const DashboardScreen()),
        );
      }
    } catch (e) {
      setState(() => _isLoading = false);
      if (mounted) {
        final isPasswordError = e is FfiException && e.isWrongPassword;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isPasswordError
                  ? 'Wrong password — please check and try again'
                  : '${widget.isCreate ? "Creation" : "Connection"} failed: $e',
            ),
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
        );
      }
    }
  }
}

// ── Provider bottom sheet ─────────────────────────────────────────────────────

void _showProviderSheet(BuildContext context, WidgetRef ref, String provider) {
  final isCloudflareGuided = provider == 'cloudflare';

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _ProviderSheet(
      provider: provider,
      isCloudflareGuided: isCloudflareGuided,
      ref: ref,
    ),
  );
}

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
  final _passwordCtrl = TextEditingController();
  // OAuth providers: this becomes the repo/folder name chosen after sign-in
  // Cloudflare: bucket path
  final _pathCtrl = TextEditingController(text: 'restic-backups');
  final _cfApiTokenCtrl = TextEditingController();
  final _repoPasswordCtrl = TextEditingController();

  bool _isLoading = false;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _pathCtrl.dispose();
    _cfApiTokenCtrl.dispose();
    _repoPasswordCtrl.dispose();
    super.dispose();
  }

  bool get _isOAuthProvider =>
      widget.provider == 'google' || widget.provider == 'onedrive';

  bool get _isICloud => widget.provider == 'icloud';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final appTheme = context.appTheme;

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

            // Info banner for OAuth providers explaining the folder-picker step
            if (_isOAuthProvider) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 15,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'After signing in, you\'ll pick a folder in your '
                        '${widget.provider == 'google' ? 'Google Drive' : 'OneDrive'}. '
                        'A new sub-folder named after your repository will be '
                        'created there automatically.',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // ── iCloud Specific Warning Banner ──
            if (_isICloud) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: appTheme.dangerSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: appTheme.danger.withValues(alpha: 0.3),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: appTheme.danger,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'iCloud Drive Requirements',
                          style: TextStyle(
                            color: appTheme.danger,
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _requirementItem(
                      cs,
                      'Use your REAL Apple ID password (NOT an app-specific one). rclone requires it to mimic the official web client.',
                    ),
                    _requirementItem(
                      cs,
                      'Advanced Data Protection (ADP) must be DISABLED on your Apple account.',
                    ),
                    _requirementItem(
                      cs,
                      'Settings → Apple ID → iCloud → "Access iCloud Data on the Web" must be ON.',
                    ),
                  ],
                ),
              ),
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

            // Repo name (OAuth) or bucket/path (Cloudflare/iCloud)
            if (_isOAuthProvider || _isICloud)
              _field(
                _pathCtrl,
                'Repository folder name',
                hint: 'restic-backups',
                helper: _isICloud
                    ? 'A folder with this name will be created at the root level of your iCloud Drive'
                    : 'A folder with this name will be created inside the location you choose after sign-in',
              )
            else
              _field(
                _pathCtrl,
                widget.provider == 'cloudflare' ? 'Bucket Name' : 'Folder path',
                hint: widget.provider == 'cloudflare'
                    ? 'my-r2-bucket'
                    : 'restic-backups',
              ),
            const SizedBox(height: 12),

            if (_isICloud) ...[
              _field(
                _cfApiTokenCtrl, // resusing this for Apple ID for simplicity in _ProviderSheetState
                'Apple ID Email',
                hint: 'user@icloud.com',
                helper: 'The primary email address for your Apple ID',
              ),
              const SizedBox(height: 12),
              _field(
                _passwordCtrl, // Apple ID password
                'Apple ID Password',
                obscure: true,
                helper:
                    'Your real Apple ID password is required. It is encrypted locally.',
              ),
              const SizedBox(height: 12),
              // We'll need another field for restic encryption password if it's iCloud
              Text(
                'Repository Encryption',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 8),
            ],

            _field(
              _isICloud ? _repoPasswordCtrl : _passwordCtrl,
              'Encryption password',
              obscure: true,
              hint: _isICloud ? 'Choose a password for your backup' : null,
              helper:
                  'Choose a strong password — required to access your backup',
            ),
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
                          : _isOAuthProvider
                          ? 'Sign in & choose folder'
                          : 'Continue to authorization',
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
      case 'cloudflare':
        return 'Connect Cloudflare R2';
      case 'icloud':
        return 'Initialise iCloud Drive';
      default:
        return 'Connect Cloud Storage';
    }
  }

  Widget _requirementItem(ColorScheme cs, String text) {
    final appTheme = context.appTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 14,
            color: appTheme.warning.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                color: cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onConnect() async {
    final path = _pathCtrl.text.trim();
    final cloudPassword = _passwordCtrl.text.trim();
    final appleId = _cfApiTokenCtrl.text.trim();
    final repoPassword = _repoPasswordCtrl.text.trim();

    if (path.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Path / name is required')));
      return;
    }

    if (_isICloud) {
      if (appleId.isEmpty || cloudPassword.isEmpty || repoPassword.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Apple ID, Password and Repo Password are required'),
          ),
        );
        return;
      }
    } else if (cloudPassword.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password and path / name are required')),
      );
      return;
    }

    if (widget.isCloudflareGuided) {
      if (appleId.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloudflare API Token is required')),
        );
        return;
      }
    }

    setState(() => _isLoading = true);

    final notifier = widget.ref.read(oAuthControllerProvider.notifier);
    Navigator.pop(context);

    if (widget.isCloudflareGuided) {
      await notifier.startCloudflareGuided(
        apiToken: appleId,
        password: cloudPassword,
        path: path,
      );
    } else if (_isICloud) {
      await notifier.startICloudGuided(
        appleId: appleId,
        password: cloudPassword,
        repoName: path,
        repoPassword: repoPassword,
      );
    } else {
      await notifier.startOAuth(
        provider: widget.provider,
        password: cloudPassword,
        // for OAuth providers `path` is the repo name; folder parent chosen later
        path: path,
      );
    }
  }
}

// ── OAuth progress overlay ────────────────────────────────────────────────────

class _OAuthOverlay extends ConsumerWidget {
  final OAuthProgressState status;
  final Object? error;

  const _OAuthOverlay({required this.status, this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      color: cs.surface.withValues(alpha: 0.95),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status.step == OAuthStep.selectBucket)
                  const _BucketPicker()
                else if (status.step == OAuthStep.selectFolder)
                  const _FolderPicker()
                else if (status.step == OAuthStep.waiting2fa)
                  const _TwoFAInput()
                else if (status.step == OAuthStep.done)
                  _doneContent(context, cs, appTheme)
                else if (status.step == OAuthStep.error || error != null)
                  _errorContent(context, ref, cs, appTheme)
                else
                  _progressContent(ref, cs),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _progressContent(WidgetRef ref, ColorScheme cs) {
    final progress = status.totalStages == 0
        ? null
        : status.currentStage / status.totalStages;
    return Column(
      children: [
        CircularProgressIndicator(color: cs.primary),
        const SizedBox(height: 24),
        Text(
          status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: cs.surfaceContainerHighest,
            color: cs.primary,
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            status.totalStages == 0
                ? 'Preparing'
                : 'Step ${status.currentStage} of ${status.totalStages}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _StageTimeline(status: status),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _doneContent(
    BuildContext context,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        Icon(Icons.check_circle_rounded, color: appTheme.success, size: 64),
        const SizedBox(height: 16),
        Text(
          'Connected!',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _errorContent(
    BuildContext context,
    WidgetRef ref,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        Icon(Icons.error_outline_rounded, color: cs.error, size: 64),
        const SizedBox(height: 16),
        Text(
          status.title.isEmpty ? 'Something went wrong' : status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          error?.toString() ?? 'An error occurred',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.8)),
        ),
        if (status.provider == 'icloud') ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.help_outline_rounded,
                      size: 14,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Troubleshooting iCloud',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _hintItem(cs, 'Ensure ADP is DISABLED on your device.'),
                _hintItem(cs, 'Use your REAL password (no app-specific).'),
                _hintItem(cs, 'Enable "Access iCloud Data on the Web".'),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try Again'),
        ),
      ],
    );
  }

  Widget _hintItem(ColorScheme cs, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          Icon(
            Icons.arrow_right_rounded,
            size: 16,
            color: cs.onSurface.withValues(alpha: 0.4),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                color: cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StageTimeline extends StatelessWidget {
  final OAuthProgressState status;

  const _StageTimeline({required this.status});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final stages = _stagesForProvider(status.provider);

    return Column(
      children: [
        for (var index = 0; index < stages.length; index++)
          Padding(
            padding: EdgeInsets.only(
              bottom: index == stages.length - 1 ? 0 : 10,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  index + 1 < status.currentStage
                      ? Icons.check_circle_rounded
                      : index + 1 == status.currentStage
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: index + 1 <= status.currentStage
                      ? cs.primary
                      : cs.onSurface.withValues(alpha: 0.25),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[index],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: index + 1 == status.currentStage
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: index + 1 <= status.currentStage
                          ? cs.onSurface
                          : cs.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<String> _stagesForProvider(String provider) {
    if (provider == 'cloudflare') {
      return const [
        'Read cloud account',
        'Choose or confirm the destination bucket',
        'Create cloud credentials',
        'Build the remote configuration',
        'Connect the cloud backend',
        'Initialize the encrypted repository',
        'Save the repository locally',
      ];
    }

    if (provider == 'icloud') {
      return const [
        'Authenticate with Apple ID',
        'Verify with Two-Factor code (2FA)',
        'Connect to iCloud Drive',
        'Initialize the encrypted repository',
        'Save the repository locally',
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
      'Initialize the encrypted repository',
      'Save the repository locally',
    ];
  }
}

// ── Cloudflare bucket picker ──────────────────────────────────────────────────

class _BucketPicker extends ConsumerWidget {
  const _BucketPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final buckets = controller.pendingBuckets;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Column(
      children: [
        const Icon(Icons.storage_rounded, size: 48),
        const SizedBox(height: 16),
        Text(
          'Select R2 Bucket',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Choose the bucket to use as the backup destination.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)),
        ),
        const SizedBox(height: 20),
        ...buckets.map(
          (b) => Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: Text(b.bucketName),
              subtitle: Text(b.accountId, style: const TextStyle(fontSize: 11)),
              onTap: () => controller.selectBucket(b.bucketName),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

// ── Cloud folder picker (Google Drive / OneDrive) ─────────────────────────────

class _FolderPicker extends ConsumerStatefulWidget {
  const _FolderPicker();

  @override
  ConsumerState<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends ConsumerState<_FolderPicker> {
  final _newFolderCtrl = TextEditingController();

  @override
  void dispose() {
    _newFolderCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final status =
        ref.watch(oAuthControllerProvider).value ??
        const OAuthProgressState.idle();
    final folders = controller.pendingFolders;
    final repoName = controller.pendingRepoName;
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final isBusy = status.isBusy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.folder_open_rounded, size: 48),
        const SizedBox(height: 16),
        const Text(
          'Choose a folder',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          'Select where to store the repository. A new restic folder named '
          '"$repoName" will be created inside the chosen location.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 8),
        // Hint banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.create_new_folder_outlined,
                size: 15,
                color: cs.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'The repository folder "$repoName" will be created inside the location you select.',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (status.actionError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: appTheme.dangerSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: appTheme.danger.withValues(alpha: 0.3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline_rounded, size: 16, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status.actionError!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: appTheme.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _newFolderCtrl,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: 'Create a new parent folder',
            hintText: 'e.g. Backups',
            helperText:
                'A new folder will be created on the cloud, then the repository will be placed inside it.',
            prefixIcon: const Icon(Icons.create_new_folder_outlined),
            suffixIcon: TextButton(
              onPressed: isBusy
                  ? null
                  : () => controller.createFolder(_newFolderCtrl.text),
              child: const Text('Create & use'),
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onSubmitted: isBusy
              ? null
              : (_) => controller.createFolder(_newFolderCtrl.text),
        ),
        const SizedBox(height: 16),
        if (isBusy) ...[
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        AbsorbPointer(
          absorbing: isBusy,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.cloud_rounded),
                  title: const Text('Root (top level)'),
                  subtitle: const Text(
                    'Create the repository folder at the top level of your storage',
                  ),
                  onTap: () => controller.selectFolder(null),
                ),
              ),
              if (folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No top-level folders found. You can use the root location or create a new folder above.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    'Or choose an existing folder:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(
                    child: Column(
                      children: folders
                          .map(
                            (f) => Card(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              child: ListTile(
                                leading: const Icon(Icons.folder_rounded),
                                title: Text(f.name),
                                onTap: () => controller.selectFolder(f.id),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

// ── iCloud 2FA Input ─────────────────────────────────────────────────────────

class _TwoFAInput extends StatefulWidget {
  const _TwoFAInput();

  @override
  State<_TwoFAInput> createState() => _TwoFAInputState();
}

class _TwoFAInputState extends State<_TwoFAInput> {
  final _codeCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, child) {
        final status = ref.watch(oAuthControllerProvider).value!;
        final cs = Theme.of(context).colorScheme;

        return Column(
          children: [
            Icon(
              Icons.security_rounded,
              size: 48,
              color: context.appTheme.info,
            ),
            const SizedBox(height: 16),
            const Text(
              'Enter Verification Code',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              status.detail,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _codeCtrl,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLength: 6,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: 8,
              ),
              decoration: InputDecoration(
                counterText: '',
                hintText: '000000',
                hintStyle: TextStyle(color: cs.outlineVariant),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (value) {
                if (value.length == 6 && !_submitting) {
                  _submit(ref);
                }
              },
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () =>
                        ref.read(oAuthControllerProvider.notifier).cancel(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _submitting ? null : () => _submit(ref),
                    child: _submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Verify'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Future<void> _submit(WidgetRef ref) async {
    final code = _codeCtrl.text.trim();
    if (code.length != 6) return;

    if (!mounted) return;
    setState(() => _submitting = true);

    try {
      await ref.read(oAuthControllerProvider.notifier).submit2FA(code);
    } catch (_) {
      // Errors are handled by the stream listener in SetupScreen
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }
}
