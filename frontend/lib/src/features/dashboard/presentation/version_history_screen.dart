import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/time_formatters.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/platform/folder_display.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/other_device_backups.dart';
import '../application/repository_browser_controller.dart';
import '../application/snapshot_version_controller.dart';
import '../application/storage_check.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import 'snapshot_diff_screen.dart';
import 'snapshot_manage_screen.dart';
import 'tone_pushed_action_header.dart';
import 'tone_ui.dart';

class VersionHistoryScreen extends ConsumerStatefulWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  /// The grouping that made [group], to find it again in a newer list.
  final SnapshotGroupBy groupBy;

  const VersionHistoryScreen({
    super.key,
    required this.repository,
    required this.group,
    this.groupBy = SnapshotGroupBy.hostPath,
  });

  @override
  ConsumerState<VersionHistoryScreen> createState() =>
      _VersionHistoryScreenState();
}

class _VersionHistoryScreenState extends ConsumerState<VersionHistoryScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(repositorySnapshotsProvider(widget.repository));
    });
  }

  @override
  Widget build(BuildContext context) {
    final repository = widget.repository;
    final snapshotsAsync = ref.watch(repositorySnapshotsProvider(repository));
    final loading = snapshotsAsync.isLoading;
    var group = widget.group;
    final loadedSnapshots = snapshotsAsync.asData?.value;
    if (loadedSnapshots != null) {
      group =
          SnapshotGroup.groupSnapshots(loadedSnapshots, groupBy: widget.groupBy)
              .where((found) => found.groupKey == widget.group.groupKey)
              .firstOrNull ??
          widget.group.copyWith(versions: const []);
    }
    final unreadable = ref.watch(
      storageCheckProvider(repository.id).select((check) => check.unreadable),
    );
    final versions = group.versions;
    final host = group.hostname.trim().isEmpty
        ? repository.name
        : group.hostname;
    // Another device's backup: browse only; the device that makes it runs,
    // edits and deletes it.
    final otherBackup = ref
        .watch(otherDeviceBackupsProvider)
        .asData
        ?.value
        .where((backup) => backup.id == repository.id)
        .firstOrNull;
    final loadError = snapshotsAsync.error;
    final otherLoginMissing =
        otherBackup != null &&
        loadError is FfiException &&
        loadError.code == 'LOGIN_NOT_FOUND';
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;

    void browse(SnapshotSummary snapshot) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SnapshotBrowserScreen(
            snapshotID: snapshot.id,
            snapshotLabel: formatVersionTime(context, snapshot.time),
            repository: repository,
          ),
        ),
      );
    }

    final emptyState = otherBackup == null
        ? const ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No versions',
            body: 'This backup has no versions yet.',
          )
        : otherLoginMissing
        ? ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: "Couldn't open ${otherBackup.name}.",
            body:
                "This device doesn't have the login for its storage. "
                '${_otherDeviceName(otherBackup)} has it.',
          )
        : const ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No versions yet',
            body: "The device that makes this backup hasn't finished one yet.",
          );

    final list = loading
        ? const SingleChildScrollView(child: ToneSkeleton(rows: 6))
        : versions.isEmpty
        ? SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.only(top: wide ? 128 : 0),
              child: emptyState,
            ),
          )
        : ListView(
            // Keeps its place when a fold or a resize changes the layout.
            key: const PageStorageKey('versions'),
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              ToneGroupCard(
                children: [
                  for (var index = 0; index < versions.length; index++)
                    _VersionRow(
                      snapshot: versions[index],
                      isLatest: index == 0,
                      onBrowse: () => browse(versions[index]),
                      onDiff: index > 0
                          ? () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => SnapshotDiffScreen(
                                    repository: repository,
                                    snapshotOld: versions[index],
                                    snapshotNew: versions[index - 1],
                                  ),
                                ),
                              );
                            }
                          : null,
                    ),
                ],
              ),
              if (unreadable > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(
                    unreadable == 1
                        ? "1 version of this backup can't be read, so it is "
                              'not listed.'
                        : "$unreadable versions of this backup can't be read, "
                              'so they are not listed.',
                    style: context.toneCaption,
                  ),
                ),
            ],
          );

    final header = TonePushedActionHeader(
      // Design titles the group with the friendly path (`~/Pictures`).
      title: friendlyFolderPath(group.displayLabel),
      subtitle: host,
      onBack: () => Navigator.of(context).maybePop(),
      wideEdgeOutset: 86,
      wideSubtitleGap: 4,
      action: otherBackup != null
          ? null
          : ToneLink(
              label: 'Manage',
              // Phone designs draw it at 14, desktop at 13.5.
              fontSize: MediaQuery.sizeOf(context).width >= toneSheetBreakpoint
                  ? 13.5
                  : 14,
              fontWeight: FontWeight.w600,
              color: MediaQuery.sizeOf(context).width >= 760
                  ? ToneRole.device.accent(Theme.of(context).brightness)
                  : context.mono.ink,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SnapshotManageScreen(
                    repository: repository,
                    group: group,
                  ),
                ),
              ),
            ),
    );

    if (wide) {
      final showEmptyLayout = !loading && versions.isEmpty;
      final showVersionsHeader = !loading && versions.isNotEmpty;
      final left = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showVersionsHeader) ...[
            const ToneSectionHeader('Versions'),
            const SizedBox(height: 8),
          ],
          Expanded(child: list),
        ],
      );
      final right = loading
          ? const Column(
              children: [
                ToneSkeleton(rows: 4),
                SizedBox(height: 10),
                ToneSkeleton(rows: 3),
              ],
            )
          : versions.isEmpty
          ? _VersionHistorySidebar(repository: repository)
          : SingleChildScrollView(
              child: _SelectedVersionPane(
                repository: repository,
                snapshot: versions.first,
                previous: versions.length > 1 ? versions[1] : null,
                onBrowse: () => browse(versions.first),
              ),
            );
      return QuietPage(
        maxWidth: 1200,
        vertical: 40,
        scrollable: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 28),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showEmptyLayout)
                    Expanded(child: left)
                  else
                    SizedBox(width: 520, child: left),
                  const SizedBox(width: 40),
                  if (showEmptyLayout)
                    SizedBox(width: 400, child: right)
                  else
                    Expanded(child: right),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return QuietPage(
      maxWidth: 720,
      vertical: 48,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 37),
          const ToneSectionHeader('Versions'),
          const SizedBox(height: 8),
          Expanded(child: list),
        ],
      ),
    );
  }
}

String _otherDeviceName(OtherDeviceBackup backup) {
  final device = backup.ownerDeviceName.trim();
  return device.isEmpty ? 'The device that made it' : device;
}

class _VersionHistorySidebar extends StatelessWidget {
  const _VersionHistorySidebar({required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SidebarActivitySection(repository: repository, limit: 3),
          const SizedBox(height: 24),
          ToneSidebarSection(
            title: 'Backup',
            child: SidebarBackupContextCard(repository: repository),
          ),
        ],
      ),
    );
  }
}

class _SelectedVersionPane extends ConsumerStatefulWidget {
  const _SelectedVersionPane({
    required this.repository,
    required this.snapshot,
    required this.previous,
    required this.onBrowse,
  });

  final RepositoryConfig repository;
  final SnapshotSummary snapshot;
  final SnapshotSummary? previous;
  final VoidCallback onBrowse;

  @override
  ConsumerState<_SelectedVersionPane> createState() =>
      _SelectedVersionPaneState();
}

class _SelectedVersionPaneState extends ConsumerState<_SelectedVersionPane> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _SelectedVersionPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot.id != widget.snapshot.id) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final snapshot = widget.snapshot;
    final details = <String>[_VersionRow._formatTime(snapshot.time)];
    if (snapshot.tags.isNotEmpty) {
      details.add(snapshot.tags.join(' · '));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Selected version'),
        const SizedBox(height: 8),
        ToneCard(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Design pane: the label box is 124 px, so the badge lands
                    // 150 px into the card.
                    Text(
                      _dateLabel(context, snapshot.time),
                      maxLines: 1,
                      style: context.toneRowTitle,
                    ),
                    // The badge sits on the design's column (150 px into the
                    // card); the gap absorbs the label's real width so the
                    // date never ellipsizes.
                    SizedBox(
                      width: _latestGap(
                        context,
                        _dateLabel(context, snapshot.time),
                        134,
                        context.toneRowTitle,
                      ),
                    ),
                    Text(
                      'LATEST',
                      style: context.toneSectionLabel.copyWith(
                        fontSize: 9.5,
                        color: mono.muted,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.repository.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: context.toneBody.copyWith(
                          fontSize: 13,
                          color: mono.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6.5),
                Text(
                  details.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.toneBody.copyWith(fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        const ToneSectionHeader('Files'),
        const SizedBox(height: 8),
        _filesSection(context),
      ],
    );
  }

  Widget _filesSection(BuildContext context) {
    final previous = widget.previous;
    if (previous == null) {
      final paths = widget.snapshot.paths;
      if (paths.isEmpty) {
        return const ToneNote('This version has no listed paths.');
      }
      return ToneGroupCard(
        children: [
          for (final path in paths)
            ToneListRow(
              title: path,
              minHeight: 56,
              showChevron: true,
              onTap: widget.onBrowse,
            ),
        ],
      );
    }
    final diffAsync = ref.watch(
      snapshotDiffProvider(
        repository: widget.repository,
        snapshotId1: previous.id,
        snapshotId2: widget.snapshot.id,
      ),
    );
    return diffAsync.when(
      loading: () => const ToneSkeleton(rows: 5),
      error: (error, _) => ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: 'Could not compute diff',
        body: uiErrorMessage(
          error,
          fallback: 'The versions could not be compared. Try again.',
        ),
      ),
      data: (diff) {
        if (diff.changes.isEmpty) {
          return const ToneEmptyState(
            subject: ToneIllustrationSubject.files,
            title: 'No file changes',
            body: 'These versions contain the same files.',
          );
        }
        final shown = _expanded
            ? diff.changes
            : diff.changes.take(toneChangeListLimit);
        return ToneGroupCard(
          children: [
            for (final change in shown)
              ToneListRow(
                title: change.path,
                minHeight: 56,
                showChevron: true,
                onTap: widget.onBrowse,
              ),
            if (diff.changes.length > toneChangeListLimit)
              ToneShowMoreRow(
                total: diff.changes.length,
                expanded: _expanded,
                onTap: () => setState(() => _expanded = !_expanded),
              ),
          ],
        );
      },
    );
  }
}

/// Design dates read "Dec 14, 9:41 AM": month, day, clock — no weekday (the
/// medium-date format adds one, and every design omits it).
String _dateLabel(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final clock = MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(local));
  return '${monthNames[local.month - 1]} ${local.day}, $clock';
}

/// Gap between a date and the LATEST badge. The designs put the badge on a
/// fixed column (their own character-width estimate), so keep it there while
/// the label keeps its natural width: at 1.3x text the gap closes to zero
/// instead of cutting the date off.
double _latestGap(
  BuildContext context,
  String label,
  double column,
  TextStyle style,
) {
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  final gap = column - width;
  return gap < 0 ? 0 : gap;
}

class _VersionRow extends StatelessWidget {
  final SnapshotSummary snapshot;
  final bool isLatest;
  final VoidCallback onBrowse;
  final VoidCallback? onDiff;

  const _VersionRow({
    required this.snapshot,
    required this.isLatest,
    required this.onBrowse,
    this.onDiff,
  });

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final versionLabel = _dateLabel(context, snapshot.time);
    final details = <String>[_formatTime(snapshot.time)];
    if (snapshot.tags.isNotEmpty) {
      details.add(snapshot.tags.join(' · '));
    }
    final accent = ToneRole.device.accent(Theme.of(context).brightness);

    return InkWell(
      onTap: onBrowse,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          // Design rows: label 14 px from the row top, details 36, pitch 64.
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 9),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              final compareBelow = constraints.maxWidth < 300 * scale;
              final wideCompare = constraints.maxWidth >= 400 * scale;
              final compareLink = onDiff == null
                  ? null
                  : ToneLink(
                      label: 'Compare',
                      onTap: onDiff,
                      color: accent,
                      fontSize: 12.5,
                    );
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Text(
                              versionLabel,
                              maxLines: 1,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13.5,
                                height: 18 / 13.5,
                                fontWeight: FontWeight.w600,
                                color: mono.ink,
                              ),
                            ),
                            // Design positions the badge on its own
                            // character-width column; the gap absorbs the
                            // difference from the label's real width, so the
                            // date never ellipsizes.
                            SizedBox(
                              width: _latestGap(
                                context,
                                versionLabel,
                                (versionLabel.length * 7.4).floorToDouble() +
                                    10,
                                TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 13.5,
                                  height: 18 / 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: mono.ink,
                                ),
                              ),
                            ),
                            if (isLatest) ...[
                              Text(
                                'LATEST',
                                style: context.toneSectionLabel.copyWith(
                                  fontSize: 9.5,
                                  color: mono.muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          details.join(' · '),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: context.toneBody.copyWith(fontSize: 12.5),
                        ),
                        if (compareBelow && compareLink != null)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: compareLink,
                          ),
                      ],
                    ),
                  ),
                  if (!compareBelow && compareLink != null) ...[
                    SizedBox(
                      width: 80,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: compareLink,
                      ),
                    ),
                    SizedBox(width: wideCompare ? 60 : 8),
                  ],
                  if (compareBelow || compareLink == null)
                    const SizedBox(width: 8),
                  QuietGlyph('chevron-right', size: 16, color: mono.faint),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} '
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
}
