import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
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
          const QuietSectionLabel('Sync'),
          QuietRow(
            title: 'Sync policy',
            subtitle: 'Mode, direction, schedule and retention',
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
