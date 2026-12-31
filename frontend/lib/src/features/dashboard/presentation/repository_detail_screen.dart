import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tap_target.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/activity_history.dart';
import '../../activity/application/latest_run_providers.dart';
import '../../backup/application/backup_queue_controller.dart';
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
import '../domain/storage_kind.dart';
import 'activity_screen.dart';
import 'version_history_screen.dart';
import '../../../core/widgets/tone/tone_button_pair.dart';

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
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;
    final hasQueue = ref
        .watch(backupQueueControllerProvider)
        .jobs
        .any((job) => job.repository.id == repository.id);
    final latestRun = ref
        .watch(latestBackupRunProvider(repository.id))
        .asData
        ?.value;
    final ignoreProblems = latestRun?.ignoreProblems ?? const [];
    void openIgnoreRules() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RepositorySettingsScreen(
            repository: repository,
            focusNeverBackUp: true,
          ),
        ),
      );
    }

    final restoreButton = ToneButton(
      label: 'Recover',
      kind: ToneButtonKind.secondary,
      icon: wide ? null : 'rotate-ccw',
      compact: wide,
      height: wide ? 36 : 48,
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
      height: wide ? 36 : 48,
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
          // The buttons sit beside the caption only while the caption keeps
          // its room: at 853 px the main column is about 270 px and "VERSIONS"
          // wrapped to "VERSIO / NS". Narrower columns stack the buttons.
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth >= 320
                ? Row(
                    children: [
                      const Expanded(child: ToneSectionHeader('Versions')),
                      SizedBox(width: 96, child: restoreButton),
                      const SizedBox(width: 8),
                      SizedBox(width: 96, child: backupButton),
                      // Leaves an 8 px inset before the column edge.
                      const SizedBox(width: 8),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const ToneSectionHeader('Versions'),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: restoreButton),
                          const SizedBox(width: 8),
                          Expanded(child: backupButton),
                        ],
                      ),
                    ],
                  ),
          )
        else
          const ToneSectionHeader('Versions'),
        // Design gap from the versions row to the filter field: 38 px on
        // desktop (15 px of it after the 36 px button row), 22 px phone.
        SizedBox(height: wide ? 15 : 8),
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
                title: 'Versions could not be loaded',
                body: 'Pull to retry.',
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
              title: 'Backup status is unavailable',
              body: 'Pull to retry.',
              icon: 'circle-alert',
            ),
          ),
        // Design gap from the facts line to the rules line: 21 px phone,
        // 22 px desktop.
        SizedBox(height: wide ? 2 : 1),
        ToneExcludeRulesLine(rules: repository.excludeRules),
        if (ignoreProblems.isNotEmpty) ...[
          // Design: the amber line sits 5 px under the rules line.
          const SizedBox(height: 5),
          ToneIgnoreProblemsLine(
            problems: ignoreProblems,
            count: latestRun?.ignoreProblemsCount,
            skipped: latestRun?.skipped ?? const [],
            finishedAt: latestRun?.finishedAt,
            onEditRules: openIgnoreRules,
          ),
        ],
        // Design gap from the rules line to the queue / actions row: 4 px phone; on desktop the versions row starts the
        // section, 6 px after the rules line and 12 px with the queue.
        SizedBox(height: wide ? (hasQueue ? 12 : 6) : 4),
        if (wide) ...[
          if (hasQueue) ...[
            BackupQueuePanel(compact: true, repositoryId: repository.id),
            const SizedBox(height: 11),
          ],
          versionsSection,
        ] else ...[
          ToneButtonPair(first: restoreButton, second: backupButton),
          const SizedBox(height: 24),
          if (hasQueue) ...[
            BackupQueuePanel(compact: true, repositoryId: repository.id),
            const SizedBox(height: 24),
          ],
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
      maxWidth: wide ? 1200 : 760,
      scrollable: false,
      child: RefreshIndicator(
        onRefresh: () => _refresh(ref),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            TonePushedHeader(
              title: repository.name,
              subtitle: repository.type == 'local'
                  ? '${storageKindLabel(repository)} · Local disk'
                  : storageKindLabel(repository),
              onBack: () => Navigator.of(context).maybePop(),
              wideEdgeOutset: 80,
              wideSubtitleGap: 4,
              trailing: SizedBox(
                height: 44,
                child: Padding(
                  padding: EdgeInsets.only(right: wide ? 0 : 40),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HeaderActionButton(
                        icon: 'sliders-horizontal',
                        tooltip: 'Backup settings',
                        // The 8 px gap is split evenly between the two tap areas.
                        maxExtendRight: 4,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => RepositorySettingsScreen(
                              repository: repository,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _HeaderActionButton(
                        icon: 'refresh-cw',
                        tooltip: 'Refresh',
                        maxExtendLeft: 4,
                        onPressed: () => _refresh(ref),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(height: wide ? 28 : 20),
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
            // Phone designs draw "scrolled to the end" with the Folder sync
            // section at y 288; the page must scroll that far,
            // so the tail clears the floating tab bar and then some.
            SizedBox(height: wide ? 40 : 310),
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
    final cutoff = ref.watch(activityHistoryCutsProvider)[repository.id];
    final items = (feed.asData?.value ?? const <ActivityFeedItem>[])
        .where((item) => cutoff == null || !item.time.isBefore(cutoff))
        .toList(growable: false);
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
                  // A run with warnings brings its own amber tile.
                  role:
                      item.role ??
                      (item.bad
                          ? ToneRole.rose
                          : switch (item.kind) {
                              ActivityKind.backup => ToneRole.green,
                              ActivityKind.recovery => ToneRole.teal,
                              ActivityKind.sync => ToneRole.violet,
                              ActivityKind.folderSync => ToneRole.violet,
                              ActivityKind.maintenance => ToneRole.green,
                            }),
                  icon:
                      item.icon ??
                      (item.bad
                          ? 'circle-alert'
                          : switch (item.kind) {
                              ActivityKind.backup => 'circle-check',
                              ActivityKind.recovery => 'rotate-ccw',
                              ActivityKind.sync => 'refresh-cw',
                              ActivityKind.folderSync => 'folders',
                              ActivityKind.maintenance => 'brush-cleaning',
                            }),
                  size: 36,
                ),
                title: item.title,
                // Draws the full subtitle ("Scheduled · 3h ago").
                subtitle: item.subtitle ?? item.detail,
                subtitleStyle: context.toneBody.copyWith(fontSize: 12),
                padding: const EdgeInsets.fromLTRB(14, 14, 16, 9),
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
    final count = stats.totalSnapshots;
    final facts = <Widget>[
      Text(
        '$count ${count == 1 ? 'version' : 'versions'}',
        style: context.toneBody.copyWith(fontSize: 13.5),
      ),
      Text(
        stats.lastBackupTime != null
            ? formatFriendlyDateTime(stats.lastBackupTime!)
            : _formatDaysAgo(stats.daysSinceLastBackup),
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
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                '·',
                style: context.toneBody.copyWith(fontSize: 13.5),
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
          Text(' saved', style: context.toneBody.copyWith(fontSize: 13.5)),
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
    final filterCount =
        (_host.isNotEmpty ? 1 : 0) +
        (_tag.isNotEmpty ? 1 : 0) +
        (_groupBy != SnapshotGroupBy.hostPath ? 1 : 0);

    Future<void> openFilters() async {
      var host = _host;
      var tag = _tag;
      var groupBy = _groupBy;
      // One row per filter; tapping a row opens its choices.
      var openRow = '';
      await showToneSheet<void>(
        context,
        title: 'Filter versions',
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setSheetState) {
            void apply() {
              if (!mounted) return;
              setState(() {
                _host = host;
                _tag = tag;
                _groupBy = groupBy;
              });
            }

            void toggleRow(String label) {
              setSheetState(() => openRow = openRow == label ? '' : label);
            }

            Widget row(String label, String value) => ToneListRow(
              title: label,
              height: 56,
              // Design `list_row` ends the value 36 px from the card edge and
              // the chevron 32 px; ToneListRow's own value slot sits 4 px
              // further left, so build the trailing pair here.
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      height: 18 / 13,
                      color: context.mono.muted,
                    ),
                  ),
                  const SizedBox(width: 4),
                  QuietGlyph(
                    'chevron-right',
                    size: 16,
                    color: context.mono.faint,
                  ),
                ],
              ),
              onTap: () => toggleRow(label),
            );

            Widget option(String label, bool selected, VoidCallback onTap) =>
                ToneChoiceRow(title: label, selected: selected, onTap: onTap);

            final groupLabel = switch (groupBy) {
              SnapshotGroupBy.hostPath => 'Host and path',
              SnapshotGroupBy.host => 'Host',
              SnapshotGroupBy.tag => 'Tag',
              SnapshotGroupBy.none => 'Individual',
            };

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ToneGroupCard(
                  children: [
                    row('Host', host.isEmpty ? 'All hosts' : host),
                    if (openRow == 'Host')
                      for (final value in ['', ...hosts])
                        option(
                          value.isEmpty ? 'All hosts' : value,
                          host == value,
                          () {
                            setSheetState(() {
                              host = value;
                              openRow = '';
                            });
                            apply();
                          },
                        ),
                    row('Tag', tag.isEmpty ? 'All tags' : tag),
                    if (openRow == 'Tag')
                      for (final value in ['', ...tags])
                        option(
                          value.isEmpty ? 'All tags' : value,
                          tag == value,
                          () {
                            setSheetState(() {
                              tag = value;
                              openRow = '';
                            });
                            apply();
                          },
                        ),
                    row('Group by', groupLabel),
                    if (openRow == 'Group by')
                      for (final value in SnapshotGroupBy.values)
                        option(
                          switch (value) {
                            SnapshotGroupBy.hostPath => 'Host and path',
                            SnapshotGroupBy.host => 'Host',
                            SnapshotGroupBy.tag => 'Tag',
                            SnapshotGroupBy.none => 'Individual',
                          },
                          groupBy == value,
                          () {
                            setSheetState(() {
                              groupBy = value;
                              openRow = '';
                            });
                            apply();
                          },
                        ),
                  ],
                ),
                const SizedBox(height: 20),
                ToneButton(
                  label: 'Done',
                  expand: true,
                  height: 48,
                  onPressed: () => Navigator.of(sheetContext).pop(),
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.center,
                  child: ToneLink(
                    label: 'Clear filters',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: context.mono.muted,
                    padding: EdgeInsets.zero,
                    onTap: () {
                      setSheetState(() {
                        host = '';
                        tag = '';
                        groupBy = SnapshotGroupBy.hostPath;
                        openRow = '';
                      });
                      apply();
                    },
                  ),
                ),
                // The design's sheet keeps 26 px under the last line; the
                // scroll view already supplies 16 of them.
                const SizedBox(height: 10),
              ],
            );
          },
        ),
      );
    }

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
          decoration:
              toneInputDecoration(
                context,
                hintText: 'Filter path, host or tag',
                // Design `field`: 52 px surface, the hint 17 px below its top.
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                prefixIcon: Padding(
                  padding: const EdgeInsets.only(left: 10, right: 6),
                  child: QuietGlyph(
                    'search',
                    size: 18,
                    color: context.mono.muted,
                  ),
                ),
                suffixIcon: IconButton(
                  tooltip: 'Filters',
                  onPressed: openFilters,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: QuietGlyph(
                    'list-filter',
                    size: 18,
                    color: filterCount > 0
                        ? ToneRole.device.accent(Theme.of(context).brightness)
                        : context.mono.muted,
                  ),
                ),
              ).copyWith(
                // The hint starts after the prefix slot, not the glyph: the design
                // puts it 44 px into the field, the default 48.
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 40,
                  minHeight: 44,
                ),
              ),
        ),
        if (filterCount > 0) ...[
          // Chips 12 px under the field, the card 16 px
          // under the chips.
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (_host.isNotEmpty)
                _FilterChip(
                  label: 'Host: $_host',
                  onRemove: () => setState(() => _host = ''),
                ),
              if (_tag.isNotEmpty)
                _FilterChip(
                  label: 'Tag: $_tag',
                  onRemove: () => setState(() => _tag = ''),
                ),
              if (_groupBy != SnapshotGroupBy.hostPath)
                _FilterChip(
                  label:
                      'Group: ${switch (_groupBy) {
                        SnapshotGroupBy.hostPath => 'Host and path',
                        SnapshotGroupBy.host => 'Host',
                        SnapshotGroupBy.tag => 'Tag',
                        SnapshotGroupBy.none => 'Individual',
                      }}',
                  onRemove: () =>
                      setState(() => _groupBy = SnapshotGroupBy.hostPath),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ] else
          // Design gap from the field to the versions card: 24 px.
          const SizedBox(height: 24),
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
                _SnapshotGroupRow(
                  repository: widget.repository,
                  group: group,
                  groupBy: _groupBy,
                ),
            ],
          ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = ToneRole.device.accent(brightness);
    // Design `chip`: the x glyph first, the label 34 px in, and the width the
    // design's 7.2 px-a-char estimate gives (132.4 px for "Host: iPhone").
    // A wider rendering (scaled text, a test font without Inter metrics) grows
    // the chip instead of clipping the label.
    final labelStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 12.5,
      height: 16 / 12.5,
      fontWeight: FontWeight.w600,
      color: mono.ink,
    );
    final painter = TextPainter(
      text: TextSpan(text: label, style: labelStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final measured = 44 + painter.width.ceilToDouble();
    painter.dispose();
    final boardWidth = label.length * 7.2 + 46;
    final width = measured > boardWidth ? measured : boardWidth;
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: width,
      layoutHeight: 32,
      child: Semantics(
        button: true,
        label: 'Remove filter $label',
        onTap: onRemove,
        excludeSemantics: true,
        child: InkWell(
          onTap: onRemove,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: width,
            height: 32,
            child: Container(
              padding: const EdgeInsets.only(left: 13, right: 8),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: accent.withValues(
                  alpha: brightness == Brightness.dark ? 0.18 : 0.10,
                ),
                border: Border.all(color: accent.withValues(alpha: 0.5)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  QuietGlyph('x', size: 14, color: accent),
                  const SizedBox(width: 7),
                  Text(label, style: labelStyle),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SnapshotGroupRow extends StatelessWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;
  final SnapshotGroupBy groupBy;

  const _SnapshotGroupRow({
    required this.repository,
    required this.group,
    required this.groupBy,
  });

  void _openLatestSnapshot(BuildContext context) {
    final latest = group.latest;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SnapshotBrowserScreen(
          snapshotID: latest.id,
          snapshotLabel: formatVersionTime(context, latest.time),
          repository: repository,
        ),
      ),
    );
  }

  void _openVersionHistory(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VersionHistoryScreen(
          repository: repository,
          group: group,
          groupBy: groupBy,
        ),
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
    ].join(' · ');

    return ToneListRow(
      // Design rows write the path the way the folder picker shows it
      // (`~/Pictures`); a full path also wraps and breaks the 64 px pitch.
      title: friendlyFolderPath(group.displayLabel),
      titleWeight: FontWeight.w600,
      subtitle: meta,
      trailing: group.versionCount > 1
          ? _SnapshotActionsButton(
              onVersionHistory: () => _openVersionHistory(context),
            )
          : null,
      trailingGap: 12,
      showChevron: true,
      onTap: () => _openLatestSnapshot(context),
      // Design rows: title 14 px from the card top, meta 36, pitch 64.
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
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
  Future<void> _showMenu() async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final box = context.findRenderObject() as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
    const width = 240.0;
    const height = 56.0;
    // Design anchors the menu to the row's ⋯ button: on phones its right
    // edge clears the versions card (40 px past the button), on desktop it
    // stops 8 px short of it, 27 px below the button's top.
    final right = wide
        ? topLeft.dx + box.size.width - 8
        : topLeft.dx + box.size.width + 40;
    final top = wide ? topLeft.dy + 27 : topLeft.dy + 21.5;
    final left = right - width;
    final action = await showMenu<_SnapshotGroupMenuAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        left,
        top,
        overlay.size.width - left - width,
        overlay.size.height - top - height,
      ),
      constraints: const BoxConstraints(minWidth: 240),
      color: context.mono.tab,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.mono.line),
      ),
      items: [
        PopupMenuItem(
          value: _SnapshotGroupMenuAction.versionHistory,
          height: 44,
          padding: const EdgeInsets.only(left: 16, right: 16),
          child: Row(
            children: [
              QuietGlyph('history', size: 16, color: context.mono.muted),
              const SizedBox(width: 20),
              const Expanded(
                child: Text(
                  'Version history',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (action == _SnapshotGroupMenuAction.versionHistory) {
      widget.onVersionHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: 32,
      layoutHeight: 32,
      child: Semantics(
        container: true,
        button: true,
        excludeSemantics: true,
        label: 'Version actions',
        onTap: () {
          unawaited(_showMenu());
        },
        child: Tooltip(
          message: 'Version actions',
          excludeFromSemantics: true,
          child: InkWell(
            onTap: () {
              unawaited(_showMenu());
            },
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mono.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: mono.line),
                  ),
                  child: QuietGlyph('ellipsis', size: 16, color: mono.muted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 32 px circular header action with a 44 px hit area capped on the side that
/// faces a close neighbour, so two actions never overlap invisibly.
class _HeaderActionButton extends StatelessWidget {
  const _HeaderActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.maxExtendLeft,
    this.maxExtendRight,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double? maxExtendLeft;
  final double? maxExtendRight;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return ToneTapTarget(
      minSize: 44,
      layoutWidth: 32,
      layoutHeight: 32,
      maxExtendLeft: maxExtendLeft,
      maxExtendRight: maxExtendRight,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          label: tooltip,
          onTap: onPressed,
          excludeSemantics: true,
          child: InkWell(
            onTap: onPressed,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mono.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: mono.line),
                  ),
                  child: QuietGlyph(icon, size: 16, color: mono.muted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
