import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/presentation/folder_sync_screen.dart';
import 'sync_conflicts_screen.dart';
import 'sync_policy_screen.dart';
import 'sync_settings_screen.dart';

class SyncHomeScreen extends StatelessWidget {
  const SyncHomeScreen({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Sync',
            subtitle: repository.name,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 36),
          QuietRow(
            title: 'Folder sync',
            subtitle: 'Mirror a working folder to your storage',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => FolderSyncScreen(repository: repository),
              ),
            ),
          ),
          QuietRow(
            title: 'Sync policy',
            subtitle: 'Advanced: mode, direction and retention',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SyncPolicyScreen(repositoryId: repository.id),
              ),
            ),
          ),
          QuietRow(
            title: 'Conflicts',
            subtitle: 'Review versions that disagree',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SyncConflictsScreen(),
              ),
            ),
          ),
          QuietRow(
            title: 'Sync activity',
            subtitle: 'Jobs and outcomes from this device',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SyncSettingsScreen(),
              ),
            ),
          ),
          const SizedBox(height: 40),
        ],
      ),
    );
  }
}
