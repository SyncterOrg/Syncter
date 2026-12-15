import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import 'snapshot_diff_screen.dart';
import 'snapshot_manage_screen.dart';

class VersionHistoryScreen extends ConsumerWidget {
  final RepositoryConfig repository;
  final SnapshotGroup group;

  const VersionHistoryScreen({
    super.key,
    required this.repository,
    required this.group,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versions = group.versions;
    final host = group.hostname.trim().isEmpty
        ? repository.name
        : group.hostname;
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    void browse(SnapshotSummary snapshot) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SnapshotBrowserScreen(
            snapshotID: snapshot.id,
            password: repository.password,
            snapshotLabel: formatVersionTime(context, snapshot.time),
            repository: repository,
          ),
        ),
      );
    }

    final list = versions.isEmpty
        ? const SingleChildScrollView(
            child: ToneEmptyState(
              subject: ToneIllustrationSubject.first,
              title: 'No versions',
              body: 'This backup has no versions yet.',
            ),
          )
        : ListView(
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
            ],
          );

    final header = TonePushedHeader(
      title: group.displayLabel,
      subtitle: host,
      onBack: () => Navigator.of(context).maybePop(),
      trailing: ToneLink(
        label: 'Manage',
        color: mono.ink,
        fontSize: 14,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                SnapshotManageScreen(repository: repository, group: group),
          ),
        ),
      ),
    );

    if (wide) {
      return QuietPage(
        maxWidth: 1160,
        vertical: 48,
        scrollable: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 32),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ToneSectionHeader('Versions'),
                        const SizedBox(height: 12),
                        Expanded(child: list),
                      ],
                    ),
                  ),
                  const SizedBox(width: 40),
                  SizedBox(
                    width: 400,
                    child: versions.isEmpty
                        ? _VersionHistorySidebar(repository: repository)
                        : SingleChildScrollView(
                            child: _SelectedVersionPane(
                              repository: repository,
                              snapshot: versions.first,
                              onBrowse: () => browse(versions.first),
                            ),
                          ),
                  ),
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
          const SizedBox(height: 32),
          const ToneSectionHeader('Versions'),
          const SizedBox(height: 12),
          Expanded(child: list),
        ],
      ),
    );
  }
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

class _SelectedVersionPane extends StatelessWidget {
  const _SelectedVersionPane({
    required this.repository,
    required this.snapshot,
    required this.onBrowse,
  });

  final RepositoryConfig repository;
  final SnapshotSummary snapshot;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final details = <String>[_VersionRow._formatTime(snapshot.time)];
    if (snapshot.tags.isNotEmpty) {
      details.add(snapshot.tags.join(' · '));
    }
    final paths = snapshot.paths;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Selected version'),
        const SizedBox(height: 8),
        ToneCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      formatVersionTime(context, snapshot.time),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneRowTitle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'LATEST',
                    style: context.toneSectionLabel.copyWith(
                      fontSize: 9.5,
                      color: mono.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                details.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.toneBody.copyWith(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              Text(
                repository.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.toneBody.copyWith(fontSize: 13, color: mono.ink),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const ToneSectionHeader('Files'),
        const SizedBox(height: 8),
        if (paths.isEmpty)
          const ToneNote('This version has no listed paths.')
        else
          ToneGroupCard(
            children: [
              for (final path in paths)
                ToneListRow(
                  title: path,
                  minHeight: 56,
                  showChevron: true,
                  onTap: onBrowse,
                ),
            ],
          ),
      ],
    );
  }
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
    final versionLabel = formatVersionTime(context, snapshot.time);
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
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            versionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 13.5,
                              height: 18 / 13.5,
                              fontWeight: FontWeight.w600,
                              color: mono.ink,
                            ),
                          ),
                        ),
                        if (isLatest) ...[
                          const SizedBox(width: 10),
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
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.toneBody.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (onDiff != null) ...[
                const SizedBox(width: 8),
                ToneLink(
                  label: 'Compare',
                  onTap: onDiff,
                  color: accent,
                  fontSize: 12.5,
                ),
              ],
              const SizedBox(width: 6),
              QuietGlyph('chevron-right', size: 16, color: mono.faint),
            ],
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
