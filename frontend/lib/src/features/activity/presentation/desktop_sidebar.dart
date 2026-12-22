import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_display.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/presentation/activity_screen.dart';
import '../../dashboard/presentation/tone_ui.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../folder_sync/domain/sync_endpoint.dart';
import '../../folder_sync/domain/sync_pair.dart';
import '../../folder_sync/presentation/folder_sync_section.dart'
    show folderSyncEndpointLabel;
import '../application/activity_history.dart';

/// Relative time used by the desktop sidebars (same wording as the dashboard
/// group rows): 3h ago, 2d ago, then the date.
String sidebarRelativeTime(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${time.year}-${time.month.toString().padLeft(2, '0')}-'
      '${time.day.toString().padLeft(2, '0')}';
}

/// The desktop sidebar's Activity block: the latest history rows for this
/// backup, read from the real activity feed.
class SidebarActivitySection extends ConsumerWidget {
  const SidebarActivitySection({
    super.key,
    required this.repository,
    this.limit = 5,
  });

  final RepositoryConfig repository;
  final int limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(activityFeedProvider(repository));
    final cutoff = ref.watch(activityHistoryCutsProvider)[repository.id];
    final allFeed = feedAsync.asData?.value ?? const <ActivityFeedItem>[];
    final feed = cutoff == null
        ? allFeed
        : allFeed
              .where((item) => !item.time.isBefore(cutoff))
              .toList(growable: false);
    if (feedAsync.isLoading && feed.isEmpty) {
      return const ToneSkeleton(rows: 3);
    }
    if (feed.isEmpty) return const SizedBox.shrink();
    return ToneSidebarSection(
      title: 'Activity',
      child: ToneGroupCard(
        children: [
          for (final item in feed.take(limit))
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
                size: 40,
              ),
              title: item.title,
              subtitle:
                  '${friendlyFolderPath(item.detail)} · '
                  '${sidebarRelativeTime(item.time)}',
              titleStyle: context.toneRowTitle.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              subtitleStyle: context.toneBody.copyWith(
                fontSize: 12,
                height: 17 / 12,
              ),
              showChevron: true,
            ),
        ],
      ),
    );
  }
}

/// The desktop sidebar's Backup context card: header row plus Versions, Last
/// backup, Size and Saved facts.
class SidebarBackupContextCard extends ConsumerWidget {
  const SidebarBackupContextCard({
    super.key,
    required this.repository,
    this.versionCount,
  });

  final RepositoryConfig repository;
  final int? versionCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(repositoryStatsProvider(repository)).asData?.value;
    final loaded = stats?.statsLoaded ?? false;
    final feed =
        ref.watch(activityFeedProvider(repository)).asData?.value ??
        const <ActivityFeedItem>[];
    final backupItems = feed
        .where(
          (item) => item.kind == ActivityKind.backup && item.snapshotId != null,
        )
        .toList(growable: false);
    final lastBackupTime = stats?.lastBackupTime;
    final fallbackTime = backupItems.isEmpty ? null : backupItems.first.time;
    final days = stats?.daysSinceLastBackup;
    final shownTime = lastBackupTime ?? fallbackTime;
    final lastBackup = shownTime != null
        ? formatFriendlyDateTime(shownTime)
        : days == null || days < 0
        ? 'Never'
        : days == 0
        ? 'Today'
        : days == 1
        ? '1 day ago'
        : '$days days ago';
    final isLocal = repository.type == 'local';

    return ToneGroupCard(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              ToneTile(
                role: isLocal ? ToneRole.device : ToneRole.cloud,
                icon: isLocal ? 'laptop' : 'cloud',
                size: 40,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      repository.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneRowTitle,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLocal ? 'This device · Local disk' : repository.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneBody.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _SidebarFactRow(
          label: 'Versions',
          value: '${versionCount ?? stats?.totalSnapshots ?? 0}',
        ),
        _SidebarFactRow(label: 'Last backup', value: lastBackup),
        _SidebarFactRow(
          label: 'Size',
          value: stats != null && loaded
              ? TransferFormatters.formatBytes(stats.totalSizeBytes)
              : '—',
        ),
        _SidebarFactRow(
          label: 'Saved',
          value: stats != null && loaded
              ? '${stats.compressionSpaceSaving.clamp(0, 100).round()}%'
              : '—',
        ),
      ],
    );
  }
}

class _SidebarFactRow extends StatelessWidget {
  const _SidebarFactRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 134,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12.5,
                height: 16 / 12.5,
                color: mono.muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13,
                height: 18 / 13,
                color: mono.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The desktop sidebar's Backup settings block: Schedule / Network / Cleanup
/// read from the location's saved backup policy.
class SidebarBackupSettingsSection extends StatelessWidget {
  const SidebarBackupSettingsSection({super.key, required this.repository});

  final RepositoryConfig? repository;

  @override
  Widget build(BuildContext context) {
    final repo = repository;
    if (repo == null) return const SizedBox.shrink();
    return ToneSidebarSection(
      title: 'Backup settings',
      child: ToneBackupSettingsCard(repository: repo),
    );
  }
}

/// The desktop sidebar's Folder sync block on Sync home: the backup's pairs
/// with name and source → destination, from the live pair table.
class SidebarFolderSyncSection extends ConsumerStatefulWidget {
  const SidebarFolderSyncSection({
    super.key,
    required this.repository,
    this.limit = 4,
  });

  final RepositoryConfig repository;
  final int limit;

  @override
  ConsumerState<SidebarFolderSyncSection> createState() =>
      _SidebarFolderSyncSectionState();
}

class _SidebarFolderSyncSectionState
    extends ConsumerState<SidebarFolderSyncSection> {
  StreamSubscription<List<SyncPair>>? _subscription;
  List<SyncPair> _pairs = const [];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant SidebarFolderSyncSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository.id != widget.repository.id) _subscribe();
  }

  @override
  void dispose() {
    final subscription = _subscription;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }

  void _subscribe() {
    final previous = _subscription;
    if (previous != null) unawaited(previous.cancel());
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      _subscription = ref
          .read(syncPairServiceProvider)
          .watchForRepository(widget.repository.id)
          .listen(
            (pairs) {
              if (!mounted) return;
              setState(() {
                _pairs = pairs;
                _loading = false;
              });
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!mounted) return;
              setState(() {
                _loading = false;
                _failed = true;
              });
            },
          );
    } on Object {
      _loading = false;
      _failed = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _failed || _pairs.isEmpty) return const SizedBox.shrink();
    return ToneSidebarSection(
      title: 'Folder sync',
      child: ToneGroupCard(
        children: [
          for (final pair in _pairs.take(widget.limit))
            ToneListRow(
              title: pair.name,
              subtitle:
                  '${_pairEndpoint(pair.sources)} → '
                  '${_pairEndpoint(pair.destinations)}',
              showChevron: true,
            ),
        ],
      ),
    );
  }

  static String _pairEndpoint(List<SyncEndpoint> endpoints) {
    if (endpoints.isEmpty) return '—';
    return folderSyncEndpointLabel(endpoints.first);
  }
}

/// Used by the sync screens that do not carry a repository (Sync activity and
/// Sync conflicts): falls back to the app's selected backup.
RepositoryConfig? sidebarSelectedRepository(WidgetRef ref) {
  return ref.watch(selectedRepositoryProvider).asData?.value;
}

/// Convenience: the whole right column for the sync screens. Sections are
/// separated by 24 px, matching the design geometry.
class DesktopSidebarColumn extends StatelessWidget {
  const DesktopSidebarColumn({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 24),
          children[i],
        ],
      ],
    );
  }
}
