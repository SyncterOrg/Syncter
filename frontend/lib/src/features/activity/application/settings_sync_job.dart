import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../folder_sync/application/folder_sync_conflicts.dart';
import '../../folder_sync/data/folder_sync_metadata_sync_service.dart';
import '../../sharing/data/sharing_service.dart';
import '../../sync/data/synced_settings_sync_service.dart';
import 'activity_jobs.dart';
import 'job_results.dart';

part 'settings_sync_job.g.dart';

/// Job id of the account settings sync shown as a job pill.
const syncingSettingsJobId = 'syncing-settings';

/// Runs the account sync as a job ("Syncing settings") and reports its
/// result through [jobResultsProvider].
@Riverpod(keepAlive: true)
class SettingsSyncJob extends _$SettingsSyncJob {
  bool _inFlight = false;

  @override
  bool build() => false;

  /// Runs the account sync once. A second call while one runs reports
  /// "Sync is already running." and does nothing.
  ///
  Future<void> run() async {
    if (_inFlight) {
      await ref
          .read(jobResultsProvider.notifier)
          .report(
            message: 'Sync is already running.',
            type: ToneToastType.info,
          );
      return;
    }
    _inFlight = true;
    final jobs = ref.read(activityJobsProvider.notifier);
    final results = ref.read(jobResultsProvider.notifier);
    jobs.register(
      const ActivityJob(
        id: syncingSettingsJobId,
        role: ToneRole.violet,
        icon: 'cloud',
        title: 'Syncing settings',
        subtitle: 'Syncing…',
      ),
    );

    String message;
    String? sub;
    ToneToastType type;
    String? actionLabel;
    VoidCallback? onAction;
    try {
      final settingsResult = await ref
          .read(syncedSettingsSyncServiceProvider)
          .syncDocuments();
      final pairs = await ref
          .read(folderSyncMetadataSyncServiceProvider)
          .sync();
      try {
        await ref.read(sharingServiceProvider).publishIdentity();
      } catch (_) {
        // Sharing is optional: the settings themselves were synced.
      }

      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(repositoriesProvider);

      if (settingsResult.skipped) {
        message = 'Log in to the sync backend before syncing.';
        type = ToneToastType.warning;
      } else if (pairs.cloudUnavailable) {
        throw StateError('folder pairs not synced');
      } else {
        final changes = settingsResult.pulledCount + settingsResult.pushedCount;
        message = 'Sync complete.';
        sub = _syncSummary(changes);
        type = ToneToastType.success;
      }
    } catch (error) {
      debugPrint('[SettingsSyncJob] sync failed: $error');
      message = 'Sync failed. Check your connection and try again.';
      type = ToneToastType.error;
      actionLabel = 'Retry';
      onAction = () =>
          unawaited(ref.read(settingsSyncJobProvider.notifier).run());
    } finally {
      jobs.remove(syncingSettingsJobId);
      _inFlight = false;
    }

    await results.report(
      message: message,
      sub: sub,
      type: type,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  static String _syncSummary(int changes) {
    if (changes == 0) return 'Everything is up to date';
    return '$changes ${changes == 1 ? 'change' : 'changes'}';
  }
}
