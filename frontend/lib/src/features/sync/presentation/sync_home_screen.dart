import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/presentation/folder_sync_screen.dart';
import '../../folder_sync/application/folder_sync_conflicts.dart';
import 'sync_activity_section.dart';
import 'sync_conflicts_screen.dart';
import 'sync_policy_screen.dart';
import 'sync_settings_screen.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';

class SyncHomeScreen extends ConsumerWidget {
  const SyncHomeScreen({super.key, this.repository});

  final RepositoryConfig? repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = this.repository;
    final conflictCount =
        ref.watch(totalSyncConflictCountProvider).asData?.value ?? 0;
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;

    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TonePushedHeader(
          title: 'Sync',
          subtitle: repository?.name,
          onBack: () => Navigator.of(context).maybePop(),
          wideEdgeOutset: 80,
          wideSubtitleGap: 4,
        ),
        SizedBox(height: wide ? 28 : 21),
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Folder sync',
              subtitle: 'Mirror a working folder to your storage',
              showChevron: true,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => FolderSyncScreen(repository: repository),
                ),
              ),
            ),
            ToneListRow(
              title: 'Sync rules',
              subtitle: 'Advanced: mode, direction and retention',
              showChevron: true,
              onTap: repository == null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SyncPolicyScreen(repositoryId: repository.id),
                      ),
                    ),
            ),
            ToneListRow(
              title: 'Conflicts',
              subtitle: 'Review versions that disagree',
              trailing: conflictCount > 0
                  ? ToneBadge(
                      conflictCount.toString(),
                      borderColor: context.mono.surface,
                    )
                  : null,
              trailingGap: 14,
              showChevron: true,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SyncConflictsScreen(),
                ),
              ),
            ),
            ToneListRow(
              title: 'Sync activity',
              subtitle: 'Jobs and outcomes from this device',
              showChevron: true,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SyncSettingsScreen(),
                ),
              ),
            ),
          ],
        ),
        if (wide) ...[
          const SizedBox(height: 24),
          const SyncActivitySection(limit: 4),
        ],
        const SizedBox(height: 40),
      ],
    );

    if (!wide) return QuietPage(maxWidth: 760, child: main);

    if (repository == null) {
      return QuietPage(
        maxWidth: 1200,
        child: Align(alignment: Alignment.topLeft, child: main),
      );
    }

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: main),
          const SizedBox(width: 40),
          SizedBox(
            width: 400,
            child: DesktopSidebarColumn(
              children: [
                SidebarActivitySection(repository: repository),
                SidebarFolderSyncSection(repository: repository),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
