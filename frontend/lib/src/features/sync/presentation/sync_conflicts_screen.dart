import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../folder_sync/application/folder_sync_conflicts.dart';
import '../../folder_sync/presentation/folder_sync_conflict_rows.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';

class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  void _refresh(WidgetRef ref) {
    ref.invalidate(unresolvedConflictGroupsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupsAsync = ref.watch(unresolvedConflictGroupsProvider);

    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;
    final repository = wide ? sidebarSelectedRepository(ref) : null;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TonePushedHeader(
          title: 'Sync conflicts',
          subtitle: 'Choose which version to keep.',
          onBack: () => Navigator.of(context).maybePop(),
          wideEdgeOutset: 80,
          wideSubtitleGap: 4,
          trailing: ToneLink(
            color: context.mono.ink,
            label: 'Refresh',
            semanticLabel: 'Refresh conflicts',
            onTap: () => _refresh(ref),
          ),
        ),
        SizedBox(height: wide ? 28 : 21),
        groupsAsync.when(
          data: (groups) => _buildContent(context, ref, groups),
          loading: () => _loading(context, 'Loading sync conflicts'),
          error: (error, _) => _loadError(context, ref, error),
        ),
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

  Widget _loading(BuildContext context, String message) {
    return AccessibleStatus(
      message: message,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: ToneSkeleton(rows: 4, semanticsLabel: message),
      ),
    );
  }

  Widget _loadError(BuildContext context, WidgetRef ref, Object error) {
    final message = uiErrorMessage(
      error,
      fallback: 'Sync conflicts could not be loaded. Check your connection and try again.',
    );

    return AccessibleStatus(
      message: 'Could not load sync conflicts. $message',
      child: ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: 'Could not load sync conflicts',
        body: message,
        actionLabel: 'Retry',
        onAction: () => _refresh(ref),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref,
    List<PairConflicts> groups,
  ) {
    if (groups.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.sizeOf(context).width >= 760 ? 128 : 24,
          bottom: 24,
        ),
        child: ToneEmptyState(
          subject: ToneIllustrationSubject.done,
          title: 'No conflicts waiting',
          body: 'A conflict appears when the same file changed on two devices before they synced.',
          actionLabel: 'Check again',
          onAction: () => _refresh(ref),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in groups) ...[
          ToneSectionLabel(group.pair.name),
          FolderSyncConflictRows(
            pairId: group.pair.id,
            conflicts: group.conflicts,
          ),
          const SizedBox(height: 20),
        ],
      ],
    );
  }
}
