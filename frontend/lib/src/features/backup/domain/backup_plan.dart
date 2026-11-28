import '../../sync/domain/sync_types.dart';

/// How often a location's backup runs on its own.
enum BackupFrequency {
  daily('@daily', 'Every day'),
  hourly('@hourly', 'Every hour'),
  weekly('@weekly', 'Every week'),
  manual(null, 'Only when I choose');

  const BackupFrequency(this.cron, this.label);

  /// The cron macro stored in [SyncPolicy.cronExpression].
  final String? cron;
  final String label;

  static BackupFrequency of(SyncPolicy policy) {
    if (policy.trigger != SyncTrigger.scheduled) return manual;
    final cron = policy.cronExpression?.trim();
    return values.firstWhere((f) => f.cron == cron, orElse: () => daily);
  }
}

/// True once folders have been chosen for this location's backup.
bool hasBackupPlan(SyncPolicy policy) =>
    policy.mode == SyncMode.backup && policy.syncSources.isNotEmpty;

/// "2 folders · Every day", or null when no plan is set.
String? backupPlanSummary(SyncPolicy policy) {
  if (!hasBackupPlan(policy)) return null;
  final count = policy.syncSources.length;
  final folders = count == 1 ? '1 folder' : '$count folders';
  return '$folders · ${BackupFrequency.of(policy).label}';
}

/// [policy] with the chosen folders and frequency; other settings are kept.
SyncPolicy withBackupPlan(
  SyncPolicy policy, {
  required List<String> folders,
  required BackupFrequency frequency,
}) {
  return SyncPolicy(
    mode: SyncMode.backup,
    direction: policy.direction,
    trigger: frequency == BackupFrequency.manual
        ? SyncTrigger.manual
        : SyncTrigger.scheduled,
    cronExpression: frequency.cron,
    debounceSeconds: policy.debounceSeconds,
    conflictResolution: policy.conflictResolution,
    syncSources: List.unmodifiable(folders),
    retention: policy.retention,
    network: policy.network,
    batteryAware: policy.batteryAware,
    chargingOnly: policy.chargingOnly,
    deleteAtDest: policy.deleteAtDest,
  );
}
