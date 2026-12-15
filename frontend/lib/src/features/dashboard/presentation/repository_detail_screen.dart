import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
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
import 'activity_screen.dart';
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
    final wide = MediaQuery.sizeOf(context).width >= 760;

    final restoreButton = ToneButton(
      label: 'Recover',
      kind: ToneButtonKind.secondary,
      icon: wide ? null : 'rotate-ccw',
      compact: wide,
      expand: true,
      semanticsLabel: restoreSupport.isAvailable
          ? 'Recover'
          : 'Recover unavailable',
      onPressed: restoreSupport.isAvailable
          ? () => _openRestore(context, ref)
          : null,
    );
    final backupButton = ToneButton(
      label: 'Back up',
      icon: wide ? null : 'hard-drive-upload',
      compact: wide,
      expand: true,
      semanticsLabel: backupSupport.isAvailable
          ? 'Back up'
          : 'Backup unavailable',
      onPressed: backupSupport.isAvailable
          ? () => _openBackup(context, ref)
          : null,
    );

    final versionsSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            children: [
              const Expanded(child: ToneSectionHeader('Versions')),
              SizedBox(width: 120, child: restoreButton),
              const SizedBox(width: 8),
              SizedBox(width: 120, child: backupButton),
            ],
          )
        else
          const ToneSectionHeader('Versions'),
        const SizedBox(height: 8),
        if (snapshotsAsync != null)
          ...snapshotsAsync.when(
            data: (snapshots) {
              if (snapshots.isEmpty) {
                return const [
                  ToneEmptyState(
                    subject: ToneIllustrationSubject.first,
                    title: 'No versions yet',
                    body: 'Run a backup to start browsing history for this backup.',
                  ),
                ];
              }
              return [
                _SnapshotExplorer(repository: repository, snapshots: snapshots),
              ];
            },
            loading: () => const [ToneSkeleton(rows: 3)],
            error: (error, _) => const [
              ToneBanner(
                role: ToneRole.rose,
                title: 'Versions could not be loaded. Pull to retry.',
                icon: 'circle-alert',
              ),
            ],
          ),
      ],
    );

    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!availability.isAvailable)
          ToneBanner(
            role: ToneRole.amber,
            title:
                availability.reason ??
                'This backup is unavailable in the current app variant.',
            icon: 'cloud-off',
          )
        else
          statsAsync!.when(
            data: (stats) => _RepositoryFacts(stats: stats),
            loading: () => Text(
              'Loading status…',
              style: context.toneBody.copyWith(fontSize: 13.5),
            ),
            error: (error, _) => const ToneBanner(
              role: ToneRole.rose,
              title: 'Backup status is unavailable. Pull to retry.',
              icon: 'circle-alert',
            ),
          ),
        const SizedBox(height: 16),
        BackupQueuePanel(compact: true, repositoryId: repository.id),
        SizedBox(height: wide ? 8 : 20),
        if (!wide) ...[
          Row(
            children: [
              Expanded(child: restoreButton),
              const SizedBox(width: 12),
              Expanded(child: backupButton),
            ],
          ),
          const SizedBox(height: 28),
        ],
        if (wide)
          versionsSection
        else ...[
          versionsSection,
          const SizedBox(height: 32),
          FolderSyncSection(repository: repository),
        ],
      ],
    );

    final sidebar = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FolderSyncSection(repository: repository),
        const SizedBox(height: 24),
        _ActivitySection(repository: repository),
      ],
    );

    return QuietPage(
      maxWidth: 1160,
      scrollable: false,
      child: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            TonePushedHeader(
              title: repository.name,
              subtitle: '${_backupKind(repository)} · ${repository.path}',
              onBack: () => Navigator.of(context).maybePop(),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ToneIconButton(
                    icon: 'sliders-horizontal',
                    tooltip: 'Backup settings',
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            RepositorySettingsScreen(repository: repository),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ToneIconButton(
                    icon: 'refresh-cw',
                    tooltip: 'Refresh',
                    onPressed: () => _refresh(ref),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: mainColumn),
                  const SizedBox(width: 40),
                  SizedBox(width: 400, child: sidebar),
                ],
              )
            else
              mainColumn,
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

class _ActivitySection extends ConsumerWidget {
  const _ActivitySection({required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(activityFeedProvider(repository));
    final items = feed.asData?.value ?? const <ActivityFeedItem>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Activity'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            for (final item in items.take(3))
              ToneListRow(
                leading: ToneTile(
                  role: item.bad
                      ? ToneRole.rose
                      : switch (item.kind) {
                          ActivityKind.backup => ToneRole.green,
                          ActivityKind.recovery => ToneRole.teal,
                          ActivityKind.sync => ToneRole.violet,
                          ActivityKind.folderSync => ToneRole.violet,
                          ActivityKind.maintenance => ToneRole.green,
                        },
                  icon: item.bad
                      ? 'circle-alert'
                      : switch (item.kind) {
                          ActivityKind.backup => 'circle-check',
                          ActivityKind.recovery => 'rotate-ccw',
                          ActivityKind.sync => 'refresh-cw',
                          ActivityKind.folderSync => 'folders',
                          ActivityKind.maintenance => 'brush-cleaning',
                        },
                  size: 36,
                ),
                title: item.title,
                subtitle: item.detail,
                showChevron: false,
                titleStyle: context.toneBody.copyWith(
                  color: context.mono.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
          ],
        ),
      ],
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
    final mono = context.mono;
    final count = stats.totalSnapshots;
    final facts = <Widget>[
      Text(
        '$count ${count == 1 ? 'version' : 'versions'}',
        style: context.toneBody.copyWith(fontSize: 13.5),
      ),
      Text(
        _formatDaysAgo(stats.daysSinceLastBackup),
        style: context.toneBody.copyWith(fontSize: 13.5),
      ),
      if (stats.statsLoaded)
        Text(
          TransferFormatters.formatBytes(stats.totalSizeBytes),
          style: context.toneBody.copyWith(fontSize: 13.5),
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
                style: context.toneBody.copyWith(
                  fontSize: 13.5,
                  color: mono.faint,
                ),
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
          Text(
            '$normalized%',
            style: context.toneBody.copyWith(fontSize: 13.5),
          ),
          Text(
            ' saved',
            style: context.toneBody.copyWith(
              fontSize: 13.5,
              color: context.mono.faint,
            ),
          ),
        ],
      ),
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _query,
          onChanged: (_) => setState(() {}),
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            height: 20 / 15,
            color: context.mono.ink,
          ),
          decoration: toneInputDecoration(
            context,
            hintText: 'Filter path, host or tag',
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 14, right: 6),
              child: QuietGlyph('search', size: 18, color: context.mono.muted),
            ),
          ),
        ),
        const SizedBox(height: 10),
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
        const SizedBox(height: 12),
        if (groups.isEmpty)
          const ToneEmptyState(
            subject: ToneIllustrationSubject.search,
            title: 'No matching versions',
            body: 'Clear the filters to see all backup versions.',
          )
        else
          ToneGroupCard(
            children: [
              for (final group in groups)
                _SnapshotGroupRow(repository: widget.repository, group: group),
            ],
          ),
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
    final mono = context.mono;
    final labelStyle = context.toneCaption.copyWith(color: mono.faint);
    final labelText = Text('$label:', style: labelStyle);
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelWidth = (TextPainter(
          text: TextSpan(text: '$label:', style: labelStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout()).width;
        final maxDropdown = (constraints.maxWidth - labelWidth - 4).clamp(
          60.0,
          double.infinity,
        );
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            labelText,
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxDropdown),
              child: IntrinsicWidth(
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<T>(
                    value: value,
                    isDense: true,
                    isExpanded: true,
                    dropdownColor: mono.sheet,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                      height: 1.2,
                      color: mono.muted,
                    ),
                    icon: QuietGlyph(
                      'chevron-down',
                      size: 14,
                      color: mono.muted,
                    ),
                    selectedItemBuilder: (context) => [
                      for (final item in values)
                        Text(
                          display(item),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                    items: [
                      for (final item in values)
                        DropdownMenuItem<T>(
                          value: item,
                          child: Text(display(item)),
                        ),
                    ],
                    onChanged: (next) {
                      if (next != null) onChanged(next);
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SnapshotGroupRow extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  const _SnapshotGroupRow({required this.repository, required this.group});

  void _openLatestSnapshot(BuildContext context) {
    final latest = group.latest;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SnapshotBrowserScreen(
          snapshotID: latest.id,
          password: repository.password,
          snapshotLabel: formatVersionTime(context, latest.time),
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

    return ToneListRow(
      title: group.displayLabel,
      subtitle: meta,
      trailing: group.versionCount > 1
          ? _SnapshotActionsButton(
              onVersionHistory: () => _openVersionHistory(context),
            )
          : null,
      showChevron: true,
      onTap: () => _openLatestSnapshot(context),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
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
    final mono = context.mono;
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: 'Version actions',
      onTap: _showMenu,
      child: PopupMenuButton<_SnapshotGroupMenuAction>(
        key: _menuKey,
        tooltip: 'Version actions',
        padding: EdgeInsets.zero,
        color: mono.sheet,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ToneRadius.card),
          side: BorderSide(color: mono.line),
        ),
        onSelected: (action) {
          if (action == _SnapshotGroupMenuAction.versionHistory) {
            widget.onVersionHistory();
          }
        },
        constraints: const BoxConstraints(minWidth: 240),
        itemBuilder: (context) => [
          PopupMenuItem<_SnapshotGroupMenuAction>(
            value: _SnapshotGroupMenuAction.versionHistory,
            height: 44,
            child: Row(
              children: [
                QuietGlyph('history', size: 16, color: mono.muted),
                const SizedBox(width: 10),
                const Expanded(child: Text('Version history')),
              ],
            ),
          ),
        ],
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: mono.line),
          ),
          alignment: Alignment.center,
          child: QuietGlyph('ellipsis', size: 16, color: mono.muted),
        ),
      ),
    );
  }
}
