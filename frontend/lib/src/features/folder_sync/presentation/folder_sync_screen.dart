import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/presentation/sync_activity_section.dart';
import 'folder_sync_pair_edit_screen.dart';
import 'folder_sync_section.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';

class FolderSyncScreen extends StatelessWidget {
  const FolderSyncScreen({super.key, this.repository, this.isWeb = kIsWeb});

  final RepositoryConfig? repository;

  /// Web builds cannot run folder-sync pairs. Tests override this to cover
  /// the native-app-only state on the VM.
  final bool isWeb;

  @override
  Widget build(BuildContext context) {
    final repository = this.repository;
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;
    // On desktop with a repository the header spans the page, so "New pair"
    // lands on the page's right edge above the sidebar, as the design draws it.
    final pageHeader = wide && repository != null;
    final header = TonePushedHeader(
      title: 'Folder sync',
      subtitle: repository?.name,
      onBack: () => Navigator.of(context).maybePop(),
      // The design's page header puts "New pair" 86 px past the 1200 px page.
      wideEdgeOutset: pageHeader ? 86 : 80,
      wideSubtitleGap: 4,
      trailing: wide && repository != null
          ? ToneLink(
              label: 'New pair',
              color: ToneRole.device.accent(Theme.of(context).brightness),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      FolderSyncPairEditScreen(repository: repository),
                ),
              ),
            )
          : null,
    );
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!pageHeader) ...[header, SizedBox(height: wide ? 28 : 21)],
        if (repository == null)
          const ToneEmptyState(
            subject: ToneIllustrationSubject.sync,
            title: 'No folder sync pairs',
            body:
                'Mirror a working folder to this backup\'s storage '
                'without sending file data through Syncter cloud.',
          )
        else
          FolderSyncSection(
            repository: repository,
            showAction: !wide,
            isWeb: isWeb,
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 28),
          Row(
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
        ],
      ),
    );
  }
}
