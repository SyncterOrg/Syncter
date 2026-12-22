import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../backup/application/backup_plan_provider.dart';
import '../../backup/domain/backup_plan.dart';
import '../../sync/domain/sync_types.dart';
import '../domain/repository_config.dart';

/// The desktop sidebar's Backup settings card: Schedule / Network / Cleanup,
/// read from the location's saved backup policy.
class ToneBackupSettingsCard extends ConsumerWidget {
  const ToneBackupSettingsCard({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policyAsync = ref.watch(backupPolicyProvider(repository.id));
    return policyAsync.when(
      data: (policy) {
        final retention = policy.retention;
        final keepDays = retention.keepDaily;
        final schedule = BackupFrequency.of(policy).label;
        final network = switch (policy.network) {
          NetworkConstraint.wifiOnly => 'Wi-Fi only',
          NetworkConstraint.unmeteredOnly => 'Unmetered only',
          NetworkConstraint.any => 'Any network',
        };
        final cleanup = 'Keep $keepDays ${keepDays == 1 ? 'day' : 'days'}';
        return ToneGroupCard(
          children: [
            ToneListRow(
              leading: const ToneTile(
                role: ToneRole.amber,
                icon: 'calendar',
                size: 40,
              ),
              title: 'Schedule',
              subtitle: schedule,
              showChevron: true,
            ),
            ToneListRow(
              leading: const ToneTile(
                role: ToneRole.cloud,
                icon: 'wifi',
                size: 40,
              ),
              title: 'Network',
              subtitle: network,
              showChevron: true,
            ),
            ToneListRow(
              leading: const ToneTile(
                role: ToneRole.violet,
                icon: 'brush-cleaning',
                size: 40,
              ),
              title: 'Cleanup',
              subtitle: cleanup,
              showChevron: true,
            ),
          ],
        );
      },
      loading: () => const ToneSkeleton(rows: 3),
      error: (_, _) => const SizedBox.shrink(),
    );
  }
}

/// List cap shared by Compare versions and the Version history file list.
const int toneChangeListLimit = 10;

/// The trailing "Show all N files" / "Show fewer" row of a capped change list.
class ToneShowMoreRow extends StatelessWidget {
  const ToneShowMoreRow({
    super.key,
    required this.total,
    required this.expanded,
    required this.onTap,
    this.noun = 'files',
  });

  final int total;
  final bool expanded;
  final VoidCallback onTap;
  final String noun;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ToneLink(
          label: expanded ? 'Show fewer' : 'Show all $total $noun',
          onTap: onTap,
        ),
      ),
    );
  }
}
