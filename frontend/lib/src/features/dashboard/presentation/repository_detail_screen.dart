import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_metadata_cache_service.dart';
import '../data/repository_config_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import '../../backup/presentation/backup_queue_panel.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../settings/presentation/repository_settings_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import 'version_history_screen.dart';

class RepositoryDetailScreen extends ConsumerWidget {
  final RepositoryConfig repository;

  const RepositoryDetailScreen({super.key, required this.repository});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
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
        onRefresh: () async {
          await ref
              .read(repositoryMetadataStoreProvider)
              .removeRepositorySnapshotData(repository.id);
          ref.invalidate(repositorySnapshotsProvider(repository));
          ref.invalidate(repositoryStatsProvider(repository));
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar.large(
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
                  onPressed: () async {
                    await ref
                        .read(repositoryMetadataStoreProvider)
                        .removeRepositorySnapshotData(repository.id);
                    ref.invalidate(repositorySnapshotsProvider(repository));
                    ref.invalidate(repositoryStatsProvider(repository));
                  },
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _RepositoryHero(repository: repository),
              ),
            ),
            if (!availability.isAvailable)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: _RepositoryUnavailableCard(
                    message:
                        availability.reason ??
                        'This repository is unavailable in the current app variant.',
                  ),
                ),
              )
            else
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: statsAsync!.when(
                    data: (stats) => Row(
                      children: [
                        _StatCard(
                          title: 'Snapshots',
                          value: stats.totalSnapshots.toString(),
                          icon: Icons.history_rounded,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        _StatCard(
                          title: 'Last Backup',
                          value: _formatDaysAgo(stats.daysSinceLastBackup),
                          icon: Icons.schedule_rounded,
                          color: colorScheme.tertiary,
                        ),
                      ],
                    ),
                    loading: () => const _StatsSkeletonRow(),
                    error: (error, _) => _InlineErrorCard(
                      message: 'Unable to load repository stats: $error',
                    ),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: const BackupQueuePanel(compact: true),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.camera_alt_rounded, color: colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Snapshots',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    FilledButton.tonalIcon(
                      onPressed: restoreSupport.isAvailable
                          ? () async {
                              await ref
                                  .read(repositoryConfigServiceProvider)
                                  .setSelectedRepositoryId(repository.id);
                              if (!context.mounted) return;
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      RestoreScreen(repository: repository),
                                ),
                              );
                            }
                          : null,
                      icon: const Icon(Icons.restore_rounded),
                      label: Text(
                        restoreSupport.isAvailable
                            ? 'Restore'
                            : 'Restore unavailable',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (snapshotsAsync == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: _RepositoryUnavailableCard(
                    message:
                        availability.reason ??
                        'This repository is unavailable in the current app variant.',
                  ),
                ),
              )
            else
              ...snapshotsAsync.when(
                data: (snapshots) {
                  if (snapshots.isEmpty) {
                    return [
                      SliverToBoxAdapter(
                        child: Padding(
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
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: _SnapshotSkeletonList(),
                    ),
                  ),
                ],
                error: (error, _) => [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _InlineErrorCard(
                        message: 'Error loading snapshots: $error',
                      ),
                    ),
                  ),
                ],
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        tooltip: 'New Backup (⌘N)',
        onPressed: backupSupport.isAvailable
            ? () async {
                await ref
                    .read(repositoryConfigServiceProvider)
                    .setSelectedRepositoryId(repository.id);
                if (!context.mounted) return;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => BackupScreen(repository: repository),
                  ),
                );
              }
            : null,
        icon: const Icon(Icons.backup_rounded),
        label: Text(
          backupSupport.isAvailable ? 'Backup' : 'Backup unavailable',
        ),
      ),
    );
  }

  static String _formatDaysAgo(int? days) {
    if (days == null || days < 0) return 'Never';
    if (days == 0) return 'Today';
    if (days == 1) return '1 day ago';
    return '$days days ago';
  }
}

class _RepositoryHero extends StatelessWidget {
  final RepositoryConfig repository;

  const _RepositoryHero({required this.repository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final isLocal = repository.type == 'local';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(
            alpha: appTheme.borderOpacity,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(
                    alpha: appTheme.iconContainerOpacity,
                  ),
                  borderRadius: BorderRadius.circular(
                    appTheme.iconContainerRadius,
                  ),
                ),
                child: Icon(
                  isLocal ? Icons.storage_rounded : Icons.cloud_done_rounded,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      repository.name,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isLocal
                          ? 'Local repository'
                          : 'Remote ${repository.type}',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            repository.path,
            style: context.codeTextStyle(
              Theme.of(context).textTheme.bodyMedium,
              color: colorScheme.onSurface.withValues(alpha: 0.82),
            ),
          ),
        ],
      ),
    );
  }
}

class _RepositoryUnavailableCard extends StatelessWidget {
  final String message;

  const _RepositoryUnavailableCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      color: colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline_rounded,
              color: colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: colorScheme.onSecondaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySnapshotState extends StatelessWidget {
  final RepositoryConfig repository;

  const _EmptySnapshotState({required this.repository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
      ),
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

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(appTheme.cardRadius),
          onTap: () => _openLatestSnapshot(context),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 8,
            ),
            leading: CircleAvatar(
              backgroundColor: colorScheme.primaryContainer,
              child: Icon(
                group.versionCount > 1
                    ? Icons.layers_rounded
                    : Icons.inventory_2_rounded,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
            title: Text(
              group.displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${group.hostname} • ${_formatSnapshotTime(latest.time)}'
              '${group.versionCount > 1 ? ' • ${group.versionCount} versions' : ''}',
            ),
            trailing: group.versionCount > 1
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Chip(
                        label: Text('${group.versionCount}'),
                        visualDensity: VisualDensity.compact,
                        side: BorderSide.none,
                        backgroundColor: colorScheme.primary.withValues(
                          alpha: 0.14,
                        ),
                        labelStyle: TextStyle(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                      PopupMenuButton<_SnapshotGroupMenuAction>(
                        tooltip: 'Snapshot actions',
                        onSelected: (action) {
                          if (action ==
                              _SnapshotGroupMenuAction.versionHistory) {
                            _openVersionHistory(context);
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
                    ],
                  )
                : null,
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
      height: 82,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(appTheme.iconContainerRadius),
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

class _StatsSkeletonRow extends StatelessWidget {
  const _StatsSkeletonRow();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: const [
        Expanded(child: _StatSkeletonCard()),
        SizedBox(width: 12),
        Expanded(child: _StatSkeletonCard()),
      ],
    );
  }
}

class _StatSkeletonCard extends StatelessWidget {
  const _StatSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      height: 124,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
      ),
    );
  }
}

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
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(appTheme.cardRadius),
          border: Border.all(color: color.withValues(alpha: 0.26)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: appTheme.iconContainerOpacity),
                borderRadius: BorderRadius.circular(
                  appTheme.iconContainerRadius - 6,
                ),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(height: 16),
            Text(
              value,
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(title),
          ],
        ),
      ),
    );
  }
}

class _InlineErrorCard extends StatelessWidget {
  final String message;

  const _InlineErrorCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final appTheme = context.appTheme;
    return Card(
      color: appTheme.dangerSurface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: appTheme.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Text(message, style: TextStyle(color: appTheme.danger)),
            ),
          ],
        ),
      ),
    );
  }
}
