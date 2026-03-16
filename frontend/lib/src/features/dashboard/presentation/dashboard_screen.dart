import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../application/dashboard_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/snapshot_summary.dart';
import '../../auth/application/auth_controller.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../backup/presentation/backup_queue_panel.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  void _goBackup() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const BackupScreen()))
        .then((_) => ref.invalidate(dashboardControllerProvider));
  }

  void _goRestore() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const RestoreScreen()));
  }

  void _goSettings() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
  }

  void _goAddRepo() {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SetupScreen()))
        .then((_) => ref.invalidate(dashboardControllerProvider));
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(authControllerProvider);
    final statsAsync = ref.watch(dashboardStatsProvider);
    final snapshotsAsync = ref.watch(dashboardControllerProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardControllerProvider.future),
        child: CustomScrollView(
          slivers: [
            // ── App Bar (gradient) ─────────────────────────────────────────
            SliverAppBar(
              expandedHeight: 140,
              floating: false,
              pinned: true,
              // Force white foreground on the gradient background
              foregroundColor: Colors.white,
              flexibleSpace: FlexibleSpaceBar(
                title: Text(
                  'Hello, ${userAsync.value?.name ?? 'User'}!',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                background: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [cs.primary, cs.tertiary],
                    ),
                  ),
                ),
              ),
              actions: [
                IconButton(
                  icon: const Icon(
                    Icons.add_circle_outline_rounded,
                    color: Colors.white,
                  ),
                  tooltip: 'Add Repository',
                  onPressed: _goAddRepo,
                ),
                IconButton(
                  icon: const Icon(Icons.restore_rounded, color: Colors.white),
                  tooltip: 'Restore',
                  onPressed: _goRestore,
                ),
                IconButton(
                  icon: const Icon(Icons.settings_rounded, color: Colors.white),
                  tooltip: 'Settings',
                  onPressed: _goSettings,
                ),
              ],
            ),

            // ── Stats ──────────────────────────────────────────────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                child: Row(
                  children: [
                    _StatCard(
                      title: 'Snapshots',
                      value:
                          statsAsync.asData?.value.totalSnapshots.toString() ??
                          '-',
                      icon: Icons.camera_alt_rounded,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 12),
                    _StatCard(
                      title: 'Last Backup',
                      value: _formatDaysAgo(
                        statsAsync.asData?.value.daysSinceLastBackup,
                      ),
                      icon: Icons.schedule_rounded,
                      color: cs.tertiary,
                    ),
                  ],
                ),
              ),
            ),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: const BackupQueuePanel(),
              ),
            ),

            // ── Section header ─────────────────────────────────────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.history_rounded, color: cs.primary, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      'Snapshots',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    snapshotsAsync.isLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : IconButton(
                            icon: const Icon(Icons.refresh_rounded, size: 20),
                            onPressed: () =>
                                ref.refresh(dashboardControllerProvider.future),
                            tooltip: 'Refresh',
                          ),
                  ],
                ),
              ),
            ),

            // ── Snapshot list / empty / error ──────────────────────────────
            snapshotsAsync.when(
              data: (snapshots) {
                if (snapshots.isEmpty) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            size: 64,
                            color: cs.onSurface.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No snapshots yet',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.55),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Create your first backup to get started',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.45),
                            ),
                          ),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            onPressed: _goBackup,
                            icon: const Icon(Icons.backup_rounded),
                            label: const Text('Create Backup'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        _SnapshotTile(snapshot: snapshots[index]),
                    childCount: snapshots.length,
                  ),
                );
              },
              error: (err, _) => SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Card(
                    color: cs.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            color: cs.onErrorContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Error loading snapshots: $err',
                              style: TextStyle(color: cs.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _goBackup,
        icon: const Icon(Icons.backup_rounded),
        label: const Text('Backup'),
        // Ensure label text has enough contrast
        foregroundColor: cs.onPrimaryContainer,
        backgroundColor: cs.primaryContainer,
      ),
    );
  }

  String _formatDaysAgo(int? days) {
    if (days == null || days < 0) return 'Never';
    if (days == 0) return 'Today';
    if (days == 1) return '1 day ago';
    return '$days days';
  }
}

// ── Stat card ─────────────────────────────────────────────────────────────────

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color color;

  const _StatCard({
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.3)),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(height: 12),
            Text(
              value,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Snapshot tile ─────────────────────────────────────────────────────────────

class _SnapshotTile extends ConsumerWidget {
  final SnapshotSummary snapshot;
  const _SnapshotTile({required this.snapshot});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final s = snapshot;
    final shortId = s.id.length >= 8 ? s.id.substring(0, 8) : s.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            final repos = await ref
                .read(repositoryConfigServiceProvider)
                .getRepositories();
            if (!context.mounted) return;
            if (repos.isEmpty) return;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SnapshotBrowserScreen(
                  snapshotID: s.id,
                  password: repos.first.password,
                  snapshotLabel: shortId,
                ),
              ),
            );
          },
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            leading: CircleAvatar(
              backgroundColor: cs.primaryContainer,
              child: Icon(
                Icons.inventory_2_rounded,
                color: cs.onPrimaryContainer,
                size: 20,
              ),
            ),
            title: Text(
              s.paths.isNotEmpty ? s.paths.first : s.id,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: cs.onSurface,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${s.hostname} • ${_fmt(s.time)}',
              style: TextStyle(
                color: cs.onSurface.withValues(alpha: 0.6),
                fontSize: 12,
              ),
            ),
            trailing: IconButton(
              icon: Icon(
                Icons.info_outline_rounded,
                color: cs.onSurface.withValues(alpha: 0.45),
              ),
              tooltip: 'Snapshot info',
              onPressed: () => _showDetail(context, s),
            ),
          ),
        ),
      ),
    );
  }

  void _showDetail(BuildContext context, SnapshotSummary s) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _SnapshotDetailSheet(snapshot: s),
    );
  }

  String _fmt(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}

// ── Snapshot detail sheet ─────────────────────────────────────────────────────

class _SnapshotDetailSheet extends ConsumerWidget {
  final SnapshotSummary snapshot;
  const _SnapshotDetailSheet({required this.snapshot});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final s = snapshot;
    final shortId = s.id.length >= 8 ? s.id.substring(0, 8) : s.id;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.5,
      minChildSize: 0.3,
      maxChildSize: 0.85,
      builder: (_, controller) => Column(
        children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              children: [
                // Header
                Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: cs.primaryContainer,
                      child: Icon(
                        Icons.inventory_2_rounded,
                        color: cs.onPrimaryContainer,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Snapshot $shortId…',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            _fmtFull(s.time),
                            style: TextStyle(
                              color: cs.onSurface.withValues(alpha: 0.6),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                _DetailRow(
                  icon: Icons.fingerprint_rounded,
                  label: 'Full ID',
                  value: s.id,
                ),
                _DetailRow(
                  icon: Icons.computer_rounded,
                  label: 'Hostname',
                  value: s.hostname,
                ),
                _DetailRow(
                  icon: Icons.person_outline_rounded,
                  label: 'User',
                  value: s.username,
                ),
                _DetailRow(
                  icon: Icons.access_time_rounded,
                  label: 'Time',
                  value: _fmtFull(s.time),
                ),
                if (s.tags.isNotEmpty)
                  _DetailRow(
                    icon: Icons.label_outline_rounded,
                    label: 'Tags',
                    value: s.tags.join(', '),
                  ),
                const Divider(height: 28),
                Text(
                  'Backed-up paths',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 8),
                ...s.paths.map(
                  (p) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.folder_rounded,
                          size: 16,
                          color: cs.primary.withValues(alpha: 0.8),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            p,
                            style: TextStyle(fontSize: 13, color: cs.onSurface),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                // Browse Files button
                OutlinedButton.icon(
                  onPressed: () async {
                    final configService = ref.read(
                      repositoryConfigServiceProvider,
                    );
                    final repos = await configService.getRepositories();
                    if (!context.mounted) return;
                    if (repos.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('No repository configured.'),
                        ),
                      );
                      return;
                    }
                    final password = repos.first.password;
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SnapshotBrowserScreen(
                          snapshotID: s.id,
                          password: password,
                          snapshotLabel: shortId,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Browse Files'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Restore button
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const RestoreScreen()),
                    );
                  },
                  icon: const Icon(Icons.restore_rounded),
                  label: const Text('Restore this snapshot'),
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.tertiary,
                    foregroundColor: cs.onTertiary,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _fmtFull(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}  '
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: cs.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface.withValues(alpha: 0.55),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurface,
                    fontFamily: 'monospace',
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
