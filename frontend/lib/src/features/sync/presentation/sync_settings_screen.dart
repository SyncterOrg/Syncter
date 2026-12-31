import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../activity/application/activity_history.dart';
import '../../activity/presentation/activity_widgets.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import 'sync_activity_section.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';

/// A quiet, read-only view of the jobs this device has run.
///
/// The rules themselves live in [SyncPolicyScreen]; this screen answers "what
/// happened?".
class SyncSettingsScreen extends ConsumerStatefulWidget {
  const SyncSettingsScreen({super.key});

  @override
  ConsumerState<SyncSettingsScreen> createState() => _SyncSettingsScreenState();
}

class _SyncSettingsScreenState extends ConsumerState<SyncSettingsScreen> {
  /// The rows shown before "Show older".
  static const _first = 10;

  bool _older = false;

  void _showOlder() {
    // The first tap shows what is already read, the next ones read more.
    if (_older) {
      ref.read(historyLimitProvider(syncActivityList).notifier).showOlder();
    } else {
      setState(() => _older = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobsAsync = ref.watch(syncJobHistoryProvider);
    final limit = ref.watch(historyLimitProvider(syncActivityList));
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;
    final repository = wide ? sidebarSelectedRepository(ref) : null;
    final hasJobs = jobsAsync.asData?.value.isNotEmpty ?? false;

    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TonePushedHeader(
          title: 'Sync activity',
          subtitle: 'Recent jobs from this device.',
          onBack: () => Navigator.of(context).maybePop(),
          wideEdgeOutset: 80,
          wideSubtitleGap: 4,
        ),
        SizedBox(height: wide ? 28 : 21),
        jobsAsync.when(
          skipLoadingOnReload: true,
          data: (jobs) => jobs.isEmpty
              ? Padding(
                  padding: EdgeInsets.only(top: wide ? 128 : 24),
                  child: const ToneEmptyState(
                    subject: ToneIllustrationSubject.sync,
                    title: 'No sync jobs yet',
                    body:
                        'Run a sync from a backup\'s sync policy. Recent '
                        'jobs will appear here.',
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const ToneSectionLabel('Recent jobs'),
                    ToneGroupCard(
                      children: [
                        for (final job in jobs.take(_older ? limit : _first))
                          SyncJobRow(job: job),
                      ],
                    ),
                    if (jobs.length >= limit ||
                        (!_older && jobs.length > _first))
                      ShowOlderRow(onTap: _showOlder),
                  ],
                ),
          loading: () => const ToneSkeleton(rows: 3),
          error: (error, _) => ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: 'Could not load sync jobs',
            body: uiErrorMessage(
              error,
              fallback:
                  'Sync activity could not be loaded. Check your connection '
                  'and try again.',
            ),
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(syncJobHistoryProvider),
          ),
        ),
        if (wide && hasJobs && repository != null) ...[
          const SizedBox(height: 24),
          const ToneSectionLabel('Backup'),
          SidebarBackupContextCard(repository: repository),
        ],
        const SizedBox(height: 48),
      ],
    );

    if (!wide) return QuietPage(maxWidth: 760, child: main);

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: main),
          const SizedBox(width: 40),
          SizedBox(
            width: 400,
            child: repository == null
                ? const SizedBox.shrink()
                : DesktopSidebarColumn(
                    children: [
                      SidebarActivitySection(repository: repository),
                      SidebarBackupSettingsSection(repository: repository),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
