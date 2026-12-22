import 'dart:convert';

import '../domain/backup_versions.dart';
import '../domain/file_actions.dart';
import '../domain/transfer_job.dart';
import 'engine_call.dart';

/// The transfer queue: copies and moves, with pause, resume, retry, cancel
/// and clash answers.
class TransfersService {
  const TransfersService(this._invoke);

  final LocationsInvoker _invoke;

  Future<TransferJob> add({
    required TransferKind kind,
    required String source,
    required String dest,
  }) async {
    final data = await callEngine(
      _invoke,
      'transfersAdd',
      jsonEncode({'kind': kind.name, 'source': source, 'dest': dest}),
    );
    return TransferJob.fromJson(data);
  }

  /// Queues one upload job per absolute path, into [dest] (a folder ID). The
  /// engine checks every path before it queues any.
  Future<List<TransferJob>> addUpload({
    required List<String> paths,
    required String dest,
  }) async {
    final data = await callEngine(
      _invoke,
      'transfersAddUpload',
      jsonEncode({'paths': paths, 'dest': dest}),
    );
    return [
      for (final job in data['jobs'] as List? ?? const [])
        TransferJob.fromJson(Map<String, dynamic>.from(job as Map)),
    ];
  }

  /// Queues one download job per source (connection items) into [folder], an
  /// absolute folder on this device.
  Future<List<TransferJob>> addDownload({
    required List<String> sources,
    required String folder,
  }) async {
    final data = await callEngine(
      _invoke,
      'transfersAddDownload',
      jsonEncode({'sources': sources, 'folder': folder}),
    );
    return [
      for (final job in data['jobs'] as List? ?? const [])
        TransferJob.fromJson(Map<String, dynamic>.from(job as Map)),
    ];
  }

  /// Queues a restore of the backup item [id] into [dest]. [current] is the
  /// live item that [RestoreChoice.replace] moves to the Trash.
  Future<TransferJob> addRestore({
    required String id,
    required String dest,
    required RestoreChoice choice,
    String? current,
  }) async => TransferJob.fromJson(
    _job(await _restore(id, dest, choice, current, check: false)),
  );

  /// Throws what [addRestore] would throw, and queues nothing. The engine reads
  /// the backup and the free space for it.
  Future<void> checkRestore({
    required String id,
    required String dest,
    required RestoreChoice choice,
    String? current,
  }) => _restore(id, dest, choice, current, check: true);

  Future<Map<String, dynamic>> _restore(
    String id,
    String dest,
    RestoreChoice choice,
    String? current, {
    required bool check,
  }) => callEngine(
    _invoke,
    'transfersAddRestore',
    jsonEncode({
      'id': id,
      'dest': dest,
      'choice': choice.wire,
      if (current != null) 'current': current,
      if (check) 'check': true,
    }),
  );

  /// Queues a sync of [pair] (a sync pair ID). A dry run copies nothing. A
  /// sync already waiting or running for the pair comes back as it is.
  Future<TransferJob> addSync({
    required String pair,
    bool dryRun = false,
  }) async {
    final data = await callEngine(
      _invoke,
      'transfersAddSync',
      jsonEncode({'pair': pair, 'dry_run': dryRun}),
    );
    return TransferJob.fromJson(_job(data));
  }

  Future<List<TransferJob>> list() async {
    final data = await callEngine(_invoke, 'transfersList', '');
    return [
      for (final job in data['jobs'] as List? ?? const [])
        TransferJob.fromJson(Map<String, dynamic>.from(job as Map)),
    ];
  }

  /// Answers the clash at [target]. The engine refuses the answer when the job
  /// has moved on to another clash since.
  Future<void> answer({
    required String id,
    required String target,
    required ClashAnswer action,
    bool applyToRest = false,
  }) async {
    await callEngine(
      _invoke,
      'transfersAnswer',
      jsonEncode({
        'id': id,
        'target': target,
        'action': action.wire,
        'apply_to_rest': applyToRest,
      }),
    );
  }

  Future<void> pause(String id) => _byId('transfersPause', id);

  Future<void> resume(String id) => _byId('transfersResume', id);

  Future<void> retry(String id) => _byId('transfersRetry', id);

  Future<void> cancel(String id) => _byId('transfersCancel', id);

  Future<void> pauseAll() => callEngine(_invoke, 'transfersPauseAll', '');

  Future<void> resumeAll() => callEngine(_invoke, 'transfersResumeAll', '');

  /// Removes done, failed and cancelled jobs. Returns how many were removed.
  Future<int> clearFinished() async {
    final data = await callEngine(_invoke, 'transfersClearFinished', '');
    return (data['removed'] as num?)?.toInt() ?? 0;
  }

  /// Phones only: the queue runs while the app runs.
  Future<void> start() => callEngine(_invoke, 'transfersStart', '');

  Future<void> stop() => callEngine(_invoke, 'transfersStop', '');

  Future<void> _byId(String method, String id) async {
    await callEngine(_invoke, method, id);
  }
}

/// The job in an answer: under `job`, or the answer itself.
Map<String, dynamic> _job(Map<String, dynamic> data) =>
    Map<String, dynamic>.from(data['job'] as Map? ?? data);
