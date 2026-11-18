import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../backup/presentation/backup_queue_panel.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../folder_sync/presentation/folder_sync_section.dart';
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

String _backupKind(RepositoryConfig repository) {
  switch (repository.type) {
    case 'local':
      return 'This device';
    case 'google':
      return 'Google Drive';
    case 'onedrive':
      return 'OneDrive';
    case 'sftp':
    case 'smb':
    case 'webdav':
      return 'Network folder';
    case 's3':
    case 'b2':
      return 'Cloud storage';
    default:
      return 'Backup';
  }
}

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

    return QuietPage(
      maxWidth: 880,
      scrollable: false,
      child: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            QuietHeader(
              title: repository.name,
              subtitle: '${_backupKind(repository)} · ${repository.path}',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                // QuietHeader packs actions next to the back row when both are
                // present; the spacer keeps them at the trailing edge.
                const Spacer(),
                IconButton(
                  tooltip: 'Backup settings',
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
            const SizedBox(height: 32),
            if (!availability.isAvailable)
              _QuietNotice(
                availability.reason ??
                    'This backup is unavailable in the current app variant.',
              )
            else
              statsAsync!.when(
                data: (stats) => _RepositoryFacts(stats: stats),
                loading: () =>
                    Text('Loading status…', style: context.quietBodySm),
                error: (error, _) => _QuietNotice(
                  'Backup status is unavailable. Pull to retry.',
                  isError: true,
                ),
              ),
            const SizedBox(height: 24),
            BackupQueuePanel(compact: true, repositoryId: repository.id),
            const SizedBox(height: 24),
            FolderSyncSection(repository: repository),
            const SizedBox(height: 32),
            _SnapshotToolbar(
              onRestore: restoreSupport.isAvailable
                  ? () => _openRestore(context, ref)
                  : null,
              onBackup: backupSupport.isAvailable
                  ? () => _openBackup(context, ref)
                  : null,
            ),
            const SizedBox(height: 8),
            if (snapshotsAsync != null)
              ...snapshotsAsync.when(
                data: (snapshots) {
                  if (snapshots.isEmpty) {
                    return [
                      QuietEmptyState(
                        title: 'No versions yet',
                        body: 'Run a backup to start browsing history for this backup.',
                      ),
                    ];
                  }

                  return [
                    _SnapshotExplorer(
                      repository: repository,
                      snapshots: snapshots,
                    ),
                    const _ListEndHairline(),
                  ];
                },
                loading: () => const [_SnapshotSkeletonList()],
                error: (error, _) => [
                  const _QuietNotice(
                    'Versions could not be loaded. Pull to retry.',
                    isError: true,
                  ),
                ],
              ),
            const SizedBox(height: 40),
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

/// Snapshot facts as one quiet line: no strip, no ring, no tiles.
class _RepositoryFacts extends StatelessWidget {
  const _RepositoryFacts({required this.stats});

  final DashboardStats stats;

  @override
  Widget build(BuildContext context) {
    final count = stats.totalSnapshots;
    final facts = <Widget>[
      Text(
        '$count ${count == 1 ? 'version' : 'versions'}',
        style: context.quietBodySm,
      ),
      Text(
        _formatDaysAgo(stats.daysSinceLastBackup),
        style: context.quietBodySm,
      ),
      if (stats.statsLoaded)
        Text(
          TransferFormatters.formatBytes(stats.totalSizeBytes),
          style: context.quietBodySm,
        ),
      if (stats.statsLoaded)
        _CompressionFact(percent: stats.compressionSpaceSaving),
    ];

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 6,
      children: [
        for (var index = 0; index < facts.length; index++) ...[
          if (index > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                '·',
                style: context.quietBodySm.copyWith(color: context.quietFaint),
              ),
            ),
          facts[index],
        ],
      ],
    );
  }
}

class _CompressionFact extends StatelessWidget {
  const _CompressionFact({required this.percent});

  final double percent;

  @override
  Widget build(BuildContext context) {
    final normalized = percent.clamp(0, 100).round();
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$normalized percent storage saved by compression',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$normalized%', style: context.quietBodySm),
          Text(
            ' saved',
            style: context.quietBodySm.copyWith(color: context.quietFaint),
          ),
        ],
      ),
    );
  }
}

class _SnapshotToolbar extends StatelessWidget {
  const _SnapshotToolbar({required this.onRestore, required this.onBackup});

  final VoidCallback? onRestore;
  final VoidCallback? onBackup;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 480;
        return Row(
          children: [
            const Expanded(child: QuietSectionLabel('Versions')),
            if (compact) ...[
              IconButton(
                tooltip: onRestore == null ? 'Restore unavailable' : 'Restore',
                onPressed: onRestore,
                icon: const Icon(Icons.restore_rounded),
              ),
              IconButton.filled(
                tooltip: onBackup == null ? 'Backup unavailable' : 'Back up',
                onPressed: onBackup,
                icon: const Icon(Icons.backup_rounded),
              ),
            ] else ...[
              TextButton(onPressed: onRestore, child: const Text('Recover')),
              const SizedBox(width: 8),
              FilledButton(onPressed: onBackup, child: const Text('Back up')),
            ],
          ],
        );
      },
    );
  }
}

class _SnapshotExplorer extends StatefulWidget {
  const _SnapshotExplorer({required this.repository, required this.snapshots});

  final RepositoryConfig repository;
  final List<SnapshotSummary> snapshots;

  @override
  State<_SnapshotExplorer> createState() => _SnapshotExplorerState();
}

class _SnapshotExplorerState extends State<_SnapshotExplorer> {
  final _query = TextEditingController();
  String _host = '';
  String _tag = '';
  SnapshotGroupBy _groupBy = SnapshotGroupBy.hostPath;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hosts =
        widget.snapshots
            .map((snapshot) => snapshot.hostname)
            .where((host) => host.trim().isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final tags =
        widget.snapshots
            .expand((snapshot) => snapshot.tags)
            .where((tag) => tag.trim().isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final filtered = SnapshotGroup.filterSnapshots(
      widget.snapshots,
      query: _query.text,
      host: _host,
      tag: _tag,
    );
    final groups = SnapshotGroup.groupSnapshots(filtered, groupBy: _groupBy);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _query,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            isDense: true,
            prefixIcon: Icon(Icons.search_rounded, size: 18),
            hintText: 'Filter path, host or tag',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _FilterDropdown<String>(
              value: _host,
              values: ['', ...hosts],
              label: 'Host',
              display: (value) => value.isEmpty ? 'All hosts' : value,
              onChanged: (value) => setState(() => _host = value),
            ),
            _FilterDropdown<String>(
              value: _tag,
              values: ['', ...tags],
              label: 'Tag',
              display: (value) => value.isEmpty ? 'All tags' : value,
              onChanged: (value) => setState(() => _tag = value),
            ),
            _FilterDropdown<SnapshotGroupBy>(
              value: _groupBy,
              values: SnapshotGroupBy.values,
              label: 'Group',
              display: (value) => switch (value) {
                SnapshotGroupBy.hostPath => 'Host + path',
                SnapshotGroupBy.host => 'Host',
                SnapshotGroupBy.tag => 'Tag',
                SnapshotGroupBy.none => 'Individual',
              },
              onChanged: (value) => setState(() => _groupBy = value),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (groups.isEmpty)
          const QuietEmptyState(
            title: 'No matching versions',
            body: 'Clear the filters to see all backup versions.',
          )
        else
          for (final group in groups)
            _SnapshotGroupRow(repository: widget.repository, group: group),
      ],
    );
  }
}

class _FilterDropdown<T> extends StatelessWidget {
  const _FilterDropdown({
    required this.value,
    required this.values,
    required this.label,
    required this.display,
    required this.onChanged,
  });

  final T value;
  final List<T> values;
  final String label;
  final String Function(T) display;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label:', style: context.quietHint),
        const SizedBox(width: 4),
        DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isDense: true,
            items: [
              for (final item in values)
                DropdownMenuItem<T>(
                  value: item,
                  child: Text(display(item), style: context.quietBodySm),
                ),
            ],
            onChanged: (next) {
              if (next != null) onChanged(next);
            },
          ),
        ),
      ],
    );
  }
}

class _SnapshotGroupRow extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  const _SnapshotGroupRow({required this.repository, required this.group});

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
    final latest = group.latest;
    final meta = <String>[
      if (group.hostname.isNotEmpty) group.hostname,
      _formatSnapshotTime(latest.time),
      if (group.versionCount > 1) '${group.versionCount} versions',
      if (latest.tags.isNotEmpty) latest.tags.join(', '),
    ].join(' · ');

    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: InkWell(
        onTap: () => _openLatestSnapshot(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      group.displayLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietTitle,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietBodySm,
                    ),
                  ],
                ),
              ),
              if (group.versionCount > 1)
                _SnapshotActionsButton(
                  onVersionHistory: () => _openVersionHistory(context),
                ),
              QuietGlyph('chevron-right', size: 15, color: context.quietFaint),
            ],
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
      label: 'Version actions',
      onTap: _showMenu,
      child: PopupMenuButton<_SnapshotGroupMenuAction>(
        key: _menuKey,
        tooltip: 'Version actions',
        onSelected: (action) {
          if (action == _SnapshotGroupMenuAction.versionHistory) {
            widget.onVersionHistory();
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem<_SnapshotGroupMenuAction>(
            value: _SnapshotGroupMenuAction.versionHistory,
            child: Text('Version history'),
          ),
        ],
        icon: const Icon(Icons.more_vert_rounded),
      ),
    );
  }
}

class _QuietNotice extends StatelessWidget {
  const _QuietNotice(this.message, {this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: context.quietBodySm.copyWith(
        color: isError
            ? Theme.of(context).colorScheme.error
            : context.quietMuted,
      ),
    );
  }
}

class _ListEndHairline extends StatelessWidget {
  const _ListEndHairline();

  @override
  Widget build(BuildContext context) =>
      Container(height: 1, color: context.quietHair);
}

class _SnapshotSkeletonList extends StatelessWidget {
  const _SnapshotSkeletonList();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < 3; index++)
          Container(
            constraints: const BoxConstraints(minHeight: 64),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.quietHair)),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SnapshotSkeletonBar(width: index.isEven ? 220 : 176),
                const SizedBox(height: 8),
                const _SnapshotSkeletonBar(width: 132, height: 10),
              ],
            ),
          ),
        const _ListEndHairline(),
      ],
    );
  }
}

class _SnapshotSkeletonBar extends StatelessWidget {
  const _SnapshotSkeletonBar({required this.width, this.height = 12});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.quietHair,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}
