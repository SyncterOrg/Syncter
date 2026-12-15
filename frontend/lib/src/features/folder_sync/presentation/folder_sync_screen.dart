import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/presentation/sync_activity_section.dart';
import 'folder_sync_pair_edit_screen.dart';
import 'folder_sync_section.dart';

class FolderSyncScreen extends StatelessWidget {
  const FolderSyncScreen({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietHeader(
          title: 'Folder sync',
          subtitle: repository.name,
          onBack: () => Navigator.of(context).maybePop(),
          actions: [
            if (wide)
              ToneLink(
                label: 'New pair',
                color: ToneRole.device.accent(Theme.of(context).brightness),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        FolderSyncPairEditScreen(repository: repository),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FolderSyncSection(repository: repository, showAction: !wide),
        if (wide) ...[
          const SizedBox(height: 24),
          const SyncActivitySection(limit: 4),
        ],
        const SizedBox(height: 40),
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
            child: DesktopSidebarColumn(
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
