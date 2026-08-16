import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../backup/presentation/backup_queue_panel.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../settings/presentation/repository_settings_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../data/repository_metadata_cache_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import 'version_history_screen.dart';

class RepositoryDetailScreen extends ConsumerWidget {
  final RepositoryConfig repository;

  const RepositoryDetailScreen({super.key, required this.repository});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final operations = RepositoryCapabilities.operationsFor(repository);
    final availability = operations.availability;
    final restoreSupport = operations.restore;
    final backupSupport = operations.backup;
    final snapshotsAsync = availability.isAvailable
        ? ref.watch(repositorySnapshotsProvider(repository))
        : null;
    final statsAsync = availability.isAvailable
        ? ref.watch(repositoryStatsProvider(repository))
        : null;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar(
              pinned: true,
              title: Text(repository.name),
              actions: [
                IconButton(
                  tooltip: 'Repository Settings',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          RepositorySettingsScreen(repository: repository),
                    ),
                  ),
                  icon: const Icon(Icons.tune_rounded),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: () => _refresh(ref),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: _CenteredSection(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: _RepositoryLocation(repository: repository),
              ),
            ),
            if (!availability.isAvailable)
              SliverToBoxAdapter(
                child: _CenteredSection(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _RepositoryUnavailableCard(
                    message:
                        availability.reason ??
                        'This repository is unavailable in the current app variant.',
                  ),
                ),
              )
            else
              SliverToBoxAdapter(
                child: _CenteredSection(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: statsAsync!.when(
                    data: (stats) => _RepositoryStatusStrip(stats: stats),
                    loading: () => const _RepositoryStatusSkeleton(),
                    error: (error, _) => _InlineNotice(
                      message:
                          'Repository status is unavailable. Pull to retry.',
                      isError: true,
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: _CenteredSection(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: BackupQueuePanel(
                  compact: true,
                  repositoryId: repository.id,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _CenteredSection(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
                child: _SnapshotToolbar(
                  onRestore: restoreSupport.isAvailable
                      ? () => _openRestore(context, ref)
                      : null,
                  onBackup: backupSupport.isAvailable
                      ? () => _openBackup(context, ref)
                      : null,
                ),
              ),
            ),
            if (snapshotsAsync != null)
              ...snapshotsAsync.when(
                data: (snapshots) {
                  if (snapshots.isEmpty) {
                    return [
                      SliverToBoxAdapter(
                        child: _CenteredSection(
                          padding: const EdgeInsets.all(24),
                          child: _EmptySnapshotState(repository: repository),
                        ),
                      ),
                    ];
                  }

                  final groups = SnapshotGroup.groupSnapshots(snapshots);
                  return [
                    SliverList.builder(
                      itemCount: groups.length,
                      itemBuilder: (context, index) => _SnapshotGroupTile(
                        repository: repository,
                        group: groups[index],
                      ),
                    ),
                  ];
                },
                loading: () => [
                  const SliverToBoxAdapter(
                    child: _CenteredSection(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: _SnapshotSkeletonList(),
                    ),
                  ),
                ],
                error: (error, _) => [
                  SliverToBoxAdapter(
                    child: _CenteredSection(
                      padding: const EdgeInsets.all(16),
                      child: _InlineNotice(
                        message:
                            'Snapshots could not be loaded. Pull to retry.',
                        isError: true,
                      ),
                    ),
                  ),
                ],
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh(WidgetRef ref) async {
    await ref
        .read(repositoryMetadataStoreProvider)
        .removeRepositorySnapshotData(repository.id);
    ref.invalidate(repositorySnapshotsProvider(repository));
    ref.invalidate(repositoryStatsProvider(repository));
  }

  Future<void> _openRestore(BuildContext context, WidgetRef ref) async {
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => RestoreScreen(repository: repository)),
    );
  }

  Future<void> _openBackup(BuildContext context, WidgetRef ref) async {
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => BackupScreen(repository: repository)),
    );
  }
}

String _formatDaysAgo(int? days) {
  if (days == null || days < 0) return 'Never';
  if (days == 0) return 'Today';
  if (days == 1) return '1 day ago';
  return '$days days ago';
}

class _CenteredSection extends StatelessWidget {
  const _CenteredSection({required this.child, required this.padding});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _RepositoryLocation extends StatelessWidget {
  final RepositoryConfig repository;

  const _RepositoryLocation({required this.repository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final isLocal = repository.type == 'local';

    return Material(
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(
            alpha: appTheme.borderOpacity,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(
                  appTheme.iconContainerRadius,
                ),
              ),
              child: Icon(
                isLocal ? Icons.storage_rounded : Icons.cloud_done_rounded,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isLocal ? 'Local repository' : 'Remote ${repository.type}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(
                        alpha: appTheme.mutedMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    repository.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.codeTextStyle(
                      Theme.of(context).textTheme.bodyMedium,
                      color: colorScheme.onSurface.withValues(alpha: 0.82),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RepositoryStatusStrip extends StatelessWidget {
  const _RepositoryStatusStrip({required this.stats});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: appTheme.borderOpacity,
          ),
        ),
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
      ),
      child: Row(
        children: [
          _CompressionRing(
            percent: stats.compressionSpaceSaving,
            isAvailable: stats.statsLoaded,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Wrap(
              spacing: 28,
              runSpacing: 12,
              children: [
                _StatusFact(
                  value: stats.totalSnapshots.toString(),
                  label: stats.totalSnapshots == 1 ? 'snapshot' : 'snapshots',
                ),
                _StatusFact(
                  value: _formatDaysAgo(stats.daysSinceLastBackup),
                  label: 'last backup',
                ),
                _StatusFact(
                  value: stats.statsLoaded
                      ? TransferFormatters.formatBytes(stats.totalSizeBytes)
                      : '—',
                  label: 'stored',
                ),
                if (stats.statsLoaded && stats.totalFileCount > 0)
                  _StatusFact(
                    value: _formatCount(stats.totalFileCount),
                    label: 'files',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompressionRing extends StatelessWidget {
  const _CompressionRing({required this.percent, required this.isAvailable});

  final double percent;
  final bool isAvailable;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final normalized = percent.clamp(0, 100).toDouble();

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: isAvailable
          ? '${normalized.round()} percent storage saved by compression'
          : 'Compression saving unavailable',
      child: SizedBox(
        width: 52,
        height: 52,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: CircularProgressIndicator(
                value: isAvailable ? normalized / 100 : 0,
                strokeWidth: 3,
                backgroundColor: colorScheme.surfaceContainerHighest,
                color: colorScheme.primary,
              ),
            ),
            if (isAvailable)
              Text(
                '${normalized.round()}%',
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
              )
            else
              Icon(
                Icons.storage_outlined,
                size: 19,
                color: colorScheme.onSurface.withValues(
                  alpha: appTheme.mutedMedium,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusFact extends StatelessWidget {
  const _StatusFact({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(
              alpha: appTheme.mutedMedium,
            ),
          ),
        ),
      ],
    );
  }
}

class _SnapshotToolbar extends StatelessWidget {
  const _SnapshotToolbar({required this.onRestore, required this.onBackup});

  final VoidCallback? onRestore;
  final VoidCallback? onBackup;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 520;
        return Row(
          children: [
            Text(
              'Snapshots',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            if (compact) ...[
              IconButton(
                tooltip: onRestore == null ? 'Restore unavailable' : 'Restore',
                onPressed: onRestore,
                icon: const Icon(Icons.restore_rounded),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: onBackup == null ? 'Backup unavailable' : 'Back up',
                onPressed: onBackup,
                icon: const Icon(Icons.backup_rounded),
              ),
            ] else ...[
              OutlinedButton.icon(
                onPressed: onRestore,
                icon: const Icon(Icons.restore_rounded),
                label: const Text('Restore'),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: onBackup,
                icon: const Icon(Icons.backup_rounded),
                label: const Text('Back up'),
              ),
            ],
          ],
        );
      },
    );
  }
}

String _formatCount(int value) {
  if (value < 1000) return value.toString();
  if (value < 1000000) return '${(value / 1000).toStringAsFixed(1)}K';
  return '${(value / 1000000).toStringAsFixed(1)}M';
}

class _RepositoryUnavailableCard extends StatelessWidget {
  final String message;

  const _RepositoryUnavailableCard({required this.message});

  @override
  Widget build(BuildContext context) {
    return _InlineNotice(message: message);
  }
}

class _EmptySnapshotState extends StatelessWidget {
  final RepositoryConfig repository;

  const _EmptySnapshotState({required this.repository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 48),
      child: Column(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 52,
            color: colorScheme.onSurface.withValues(alpha: 0.35),
          ),
          const SizedBox(height: 14),
          Text(
            'No snapshots in ${repository.name}',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            'Run a backup for this repository to start browsing history.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurface.withValues(
                alpha: appTheme.mutedMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SnapshotGroupTile extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  const _SnapshotGroupTile({required this.repository, required this.group});

  void _openLatestSnapshot(BuildContext context) {
    final latest = group.latest;
    final shortId = latest.id.length >= 8
        ? latest.id.substring(0, 8)
        : latest.id;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SnapshotBrowserScreen(
          snapshotID: latest.id,
          password: repository.password,
          snapshotLabel: shortId,
          repository: repository,
        ),
      ),
    );
  }

  void _openVersionHistory(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            VersionHistoryScreen(repository: repository, group: group),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final latest = group.latest;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _openLatestSnapshot(context),
              child: Container(
                constraints: const BoxConstraints(minHeight: 72),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outlineVariant.withValues(
                        alpha: appTheme.borderOpacity,
                      ),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: Icon(
                        group.versionCount > 1
                            ? Icons.folder_copy_outlined
                            : Icons.folder_outlined,
                        size: 28,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            group.displayLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${group.hostname} • ${_formatSnapshotTime(latest.time)}'
                            '${group.versionCount > 1 ? ' • ${group.versionCount} versions' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: appTheme.mutedMedium,
                                  ),
                                ),
                          ),
                        ],
                      ),
                    ),
                    if (group.versionCount > 1)
                      _SnapshotActionsButton(
                        onVersionHistory: () => _openVersionHistory(context),
                      ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colorScheme.onSurface.withValues(
                        alpha: appTheme.mutedMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _formatSnapshotTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }
}

enum _SnapshotGroupMenuAction { versionHistory }

class _SnapshotActionsButton extends StatefulWidget {
  const _SnapshotActionsButton({required this.onVersionHistory});

  final VoidCallback onVersionHistory;

  @override
  State<_SnapshotActionsButton> createState() => _SnapshotActionsButtonState();
}

class _SnapshotActionsButtonState extends State<_SnapshotActionsButton> {
  final _menuKey = GlobalKey<PopupMenuButtonState<_SnapshotGroupMenuAction>>();

  void _showMenu() => _menuKey.currentState?.showButtonMenu();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: 'Snapshot actions',
      onTap: _showMenu,
      child: PopupMenuButton<_SnapshotGroupMenuAction>(
        key: _menuKey,
        tooltip: 'Snapshot actions',
        onSelected: (action) {
          if (action == _SnapshotGroupMenuAction.versionHistory) {
            widget.onVersionHistory();
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem<_SnapshotGroupMenuAction>(
            value: _SnapshotGroupMenuAction.versionHistory,
            child: Row(
              children: [
                Icon(Icons.compare_arrows_rounded),
                SizedBox(width: 12),
                Text('Version history'),
              ],
            ),
          ),
        ],
        icon: const Icon(Icons.more_vert_rounded),
      ),
    );
  }
}

// ignore: unused_element
class _SnapshotDetailSheet extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotSummary snapshot;

  const _SnapshotDetailSheet({
    required this.repository,
    required this.snapshot,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final shortId = snapshot.id.length >= 8
        ? snapshot.id.substring(0, 8)
        : snapshot.id;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Snapshot $shortId…',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            _DetailRow(label: 'ID', value: snapshot.id),
            _DetailRow(label: 'Hostname', value: snapshot.hostname),
            _DetailRow(label: 'User', value: snapshot.username),
            _DetailRow(label: 'Time', value: snapshot.time.toIso8601String()),
            if (snapshot.tags.isNotEmpty)
              _DetailRow(label: 'Tags', value: snapshot.tags.join(', ')),
            const SizedBox(height: 12),
            Text(
              'Paths',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ...snapshot.paths.map(
              (path) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(path),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SnapshotBrowserScreen(
                            snapshotID: snapshot.id,
                            password: repository.password,
                            snapshotLabel: shortId,
                            repository: repository,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('Browse'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => RestoreScreen(repository: repository),
                        ),
                      );
                    },
                    icon: const Icon(Icons.restore_rounded),
                    label: const Text('Restore'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface.withValues(
                alpha: appTheme.mutedMedium,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(value),
        ],
      ),
    );
  }
}

class _SnapshotSkeletonList extends StatelessWidget {
  const _SnapshotSkeletonList();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        5,
        (index) => const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: _SnapshotSkeletonCard(),
        ),
      ),
    );
  }
}

class _SnapshotSkeletonCard extends StatelessWidget {
  const _SnapshotSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      height: 72,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: colorScheme.outlineVariant.withValues(
              alpha: appTheme.borderOpacity,
            ),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 28,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 14,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  height: 12,
                  width: 180,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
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

class _RepositoryStatusSkeleton extends StatelessWidget {
  const _RepositoryStatusSkeleton();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      height: 82,
      decoration: BoxDecoration(
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: appTheme.borderOpacity,
          ),
        ),
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  final String message;
  final bool isError;

  const _InlineNotice({required this.message, this.isError = false});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final foreground = colorScheme.onSurface.withValues(
      alpha: isError ? 1 : appTheme.mutedHigh,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
          color: isError ? appTheme.danger : foreground,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(message, style: TextStyle(color: foreground)),
        ),
      ],
    );
  }
}
