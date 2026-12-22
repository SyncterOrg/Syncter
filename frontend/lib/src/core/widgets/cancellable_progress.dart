import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/activity/application/activity_jobs.dart';
import 'tone/tone_tokens.dart';

/// Registers [task] as an activity job while it runs, and returns a Cancel
/// handle that calls [onCancel]. The operation is non-modal: the job appears
/// in the job pill, the job list and the Activity screen, and the user keeps
/// using the app while it runs.
///
/// Completes with [task]'s result or error (a cancelled engine call fails
/// with a cancelled `FfiException`). Without a [ProviderScope] above
/// [context] the task simply runs without a visible job.
Future<T> showCancellableProgress<T>(
  BuildContext context, {
  required String title,
  required Future<T> task,
  required Future<void> Function() onCancel,
}) async {
  ActivityJobs? jobs;
  try {
    jobs = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(activityJobsProvider.notifier);
  } on Object {
    jobs = null;
  }

  final id = 'cancellable-${DateTime.now().microsecondsSinceEpoch}';
  var cancelling = false;
  Future<void> cancel() async {
    if (cancelling) return;
    cancelling = true;
    await onCancel();
  }

  jobs?.register(
    ActivityJob(
      id: id,
      role: ToneRole.device,
      icon: 'refresh-cw',
      title: title,
      subtitle: 'Running in the background',
      onCancel: cancel,
    ),
  );

  try {
    return await task;
  } finally {
    jobs?.remove(id);
  }
}
