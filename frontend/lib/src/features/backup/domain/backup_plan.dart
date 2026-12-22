import 'package:path/path.dart' as p;

import '../../../core/ignore/exclude_rules.dart' show slashFormPath;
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

/// Why [source] can't be backed up into a local backup kept at
/// [backupPath], or null when the two don't overlap.
///
/// A source that contains the backup would copy the backup into itself on
/// every run (and any recovery made into that folder); a source inside the
/// backup is the backup's own data. Only local backups can overlap.
String? sourceOverlapProblem(
  String source, {
  required String backupPath,
  required String backupType,
}) {
  if (backupType != 'local' || backupPath.trim().isEmpty) return null;
  final a = p.normalize(source.trim());
  final b = p.normalize(backupPath.trim());
  if (p.equals(a, b) || p.isWithin(a, b)) {
    return 'This folder holds the backup itself. Choose a folder that '
        "doesn't contain it.";
  }
  if (p.isWithin(b, a)) {
    return 'This folder is inside the backup. Choose a folder outside it.';
  }
  return null;
}

/// [excludePaths] plus the folder of a local backup, so a backup never
/// archives itself even when a source folder contains it (plans saved before
/// sources were checked, or a folder the user can't avoid).
///
/// The stored path is slash form on every platform; [context]
/// is injectable so the Windows form can be produced and tested on any host.
List<String> excludeBackupLocation(
  List<String> excludePaths, {
  required String backupPath,
  required String backupType,
  p.Context? context,
}) {
  final ctx = context ?? p.context;
  final location = backupPath.trim();
  if (backupType != 'local' || location.isEmpty) return excludePaths;
  final normalized = slashFormPath(location, context: ctx);
  if (excludePaths.any((path) => ctx.equals(path, normalized))) {
    return excludePaths;
  }
  return [...excludePaths, normalized];
}
