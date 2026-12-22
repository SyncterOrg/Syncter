import 'transfer_job.dart';

/// Verb and name of a job: "Copy “brief.pdf”".
String transferTitle(TransferJob job) {
  // A sync or keep job names no file: its source is a pair or a pin.
  if (job.kind == TransferKind.sync) return 'Sync pair';
  if (job.kind == TransferKind.pin) return 'Keep on this device';
  final verb = switch (job.kind) {
    TransferKind.copy => 'Copy',
    TransferKind.move => 'Move',
    TransferKind.upload => 'Upload',
    TransferKind.download => 'Download',
    TransferKind.restore => 'Restore',
    TransferKind.sync || TransferKind.pin => '',
  };
  return '$verb “${job.sourceName}”';
}

/// Notes a job adds to its row: items it could not read, links left out of a
/// copy to a storage, and Syncter's own folders left out of an upload. Empty
/// when there are none.
List<String> transferNotes(TransferJob job) => [
  if (job.skippedItems > 0)
    job.skippedItems == 1
        ? '1 item was skipped'
        : '${job.skippedItems} items were skipped',
  if (job.skippedLinks > 0)
    job.skippedLinks == 1
        ? '1 link skipped (this place can\'t hold links)'
        : '${job.skippedLinks} links skipped (this place can\'t hold links)',
  if (job.skippedOwnFolders > 0) "Syncter's own folders were skipped.",
];

/// Second line of a job. [to] is the destination place's name when this run
/// knows it. [pausing] is true from the moment the person pauses until the
/// job stops after its current file.
String transferStatusLine(TransferJob job, {String? to, bool pausing = false}) {
  final toPart = to == null ? null : 'To $to';
  final percent = job.fraction == null
      ? null
      : '${(job.fraction! * 100).floor()}%';
  return switch (job.state) {
    TransferState.running when pausing => [
      toPart,
      job.current.isEmpty
          ? 'Finishing this file, then pausing'
          : 'Finishing ${job.current}, then pausing',
    ].whereType<String>().join(' · '),
    TransferState.running => [toPart, percent].whereType<String>().join(' · '),
    TransferState.queued => [
      toPart,
      // A kept copy can also wait for room, which its own page explains.
      job.waiting && job.kind != TransferKind.pin
          ? 'Waiting until its places can be opened'
          : 'Waiting',
    ].whereType<String>().join(' · '),
    TransferState.paused => [toPart, 'Paused'].whereType<String>().join(' · '),
    TransferState.needsAnswer => 'Waiting for your answer',
    // It did not stop: what could be read is restored, and the engine's words
    // say what is missing.
    TransferState.failed when job.errorCode == 'INCOMPLETE_RESTORE' =>
      job.errorMessage,
    TransferState.failed =>
      job.errorMessage.isEmpty ? 'Stopped' : 'Stopped · ${job.errorMessage}',
    TransferState.done => 'Done',
    TransferState.cancelled => 'Cancelled',
  };
}
