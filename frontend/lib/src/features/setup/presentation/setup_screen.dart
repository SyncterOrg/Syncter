import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../dashboard/presentation/dashboard_screen.dart';
import 'package:uuid/uuid.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../../core/ffi/repository.dart';
import '../application/oauth_controller.dart';

// ── Root screen ───────────────────────────────────────────────────────────────

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  String? _activeMode; // null | 'create' | 'connect'
  bool _handledOAuthCompletion = false;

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
                  gradient: LinearGradient(colors: [cs.primary, cs.tertiary]),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.backup_rounded,
                  color: Colors.white,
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
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primary.withValues(alpha: 0.13),
            cs.tertiary.withValues(alpha: 0.06),
          ],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [cs.primary, cs.tertiary],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: cs.primary.withValues(alpha: 0.3),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.backup_rounded,
                  color: Colors.white,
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
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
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
    return Material(
      color: cs.surface,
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
                  gradient: LinearGradient(
                    colors: gradientColors
                        .map((c) => c.withValues(alpha: 0.14))
                        .toList(),
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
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
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? iconColor : cs.outlineVariant,
          width: isSelected ? 2 : 1,
        ),
        color: isSelected ? iconColor.withValues(alpha: 0.06) : cs.surface,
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
                    color: iconColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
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

// ── Manual form (inline — replaces dialog) ────────────────────────────────────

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
  // Create always remembers; connect defaults to true but user can uncheck.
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
    final accentColor = widget.isCreate ? const Color(0xFF22C55E) : cs.primary;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.35),
          width: 1.5,
        ),
        color: cs.surfaceContainerLow,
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
            // Create always remembers — show informational chip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFF22C55E).withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.save_rounded,
                    size: 16,
                    color: Color(0xFF22C55E),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Password will be saved securely on this device',
                      style: TextStyle(
                        fontSize: 12,
                        color: const Color(0xFF22C55E).withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            // Connect — checkbox to remember password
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Passwords do not match'),
            backgroundColor: Colors.red,
          ),
        );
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
        // Connect first, then verify password is actually correct.
        await widget.ref
            .read(ffiRepositoryProvider)
            .connect(effectiveRemote, path);
        // check() surfaces the structured restic exit code from SearchKey.
        await widget.ref.read(ffiRepositoryProvider).check(password);
      }

      final repo = RepositoryConfig(
        id: const Uuid().v4(),
        name: path.split('/').last,
        path: path,
        // Always store password for create; for connect store only if remembered.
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
  // Cloudflare always uses the API-token guided flow — no browser OAuth.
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
  final _pathCtrl = TextEditingController(text: 'restic-backups');
  // Cloudflare API-token guided flow
  final _cfApiTokenCtrl = TextEditingController();

  bool _isLoading = false;

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _pathCtrl.dispose();
    _cfApiTokenCtrl.dispose();
    super.dispose();
  }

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
            const SizedBox(height: 20),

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

            _field(
              _pathCtrl,
              widget.provider == 'cloudflare' ? 'Bucket Name' : 'Folder path',
              hint: widget.provider == 'cloudflare'
                  ? 'my-r2-bucket'
                  : 'restic-backups',
            ),
            const SizedBox(height: 12),
            _field(
              _passwordCtrl,
              'Encryption password',
              obscure: true,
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
      default:
        return 'Connect Cloud Storage';
    }
  }

  Future<void> _onConnect() async {
    final password = _passwordCtrl.text.trim();
    final path = _pathCtrl.text.trim();

    if (password.isEmpty || path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password and path are required')),
      );
      return;
    }

    if (widget.isCloudflareGuided) {
      if (_cfApiTokenCtrl.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cloudflare API Token is required')),
        );
        return;
      }
    }

    setState(() => _isLoading = true);

    // Capture the notifier BEFORE dismissing the sheet so the WidgetRef
    // remains valid (the sheet is unmounted after Navigator.pop).
    final notifier = widget.ref.read(oAuthControllerProvider.notifier);
    Navigator.pop(context);

    if (widget.isCloudflareGuided) {
      await notifier.startCloudflareGuided(
        apiToken: _cfApiTokenCtrl.text.trim(),
        password: password,
        path: path,
      );
    } else {
      await notifier.startOAuth(
        provider: widget.provider,
        password: password,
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
                  _BucketPicker()
                else if (status.step == OAuthStep.done)
                  _doneContent(cs)
                else if (status.step == OAuthStep.error || error != null)
                  _errorContent(context, ref, cs)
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

  Widget _doneContent(ColorScheme cs) {
    return Column(
      children: [
        Icon(Icons.check_circle_rounded, color: Colors.green, size: 64),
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

  Widget _errorContent(BuildContext context, WidgetRef ref, ColorScheme cs) {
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
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try Again'),
        ),
      ],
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
            padding: EdgeInsets.only(bottom: index == stages.length - 1 ? 0 : 10),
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

    return const [
      'Open the provider authorization page',
      'Wait for browser sign-in to finish',
      'Exchange the authorization for credentials',
      'Load provider-specific cloud details',
      'Build the remote configuration',
      'Connect the cloud backend',
      'Initialize the encrypted repository',
      'Save the repository locally',
    ];
  }
}

class _BucketPicker extends ConsumerWidget {
  const _BucketPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final buckets = controller.pendingBuckets;
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        const Icon(Icons.storage_rounded, size: 48),
        const SizedBox(height: 16),
        Text(
          'Select R2 Bucket',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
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

// ── Provider bottom sheet ─────────────────────────────────────────────────────
