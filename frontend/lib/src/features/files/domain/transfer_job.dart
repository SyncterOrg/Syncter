import 'entry_status.dart';
import 'typed_path.dart';

/// Kind of a transfer job, as the engine names it.
enum TransferKind {
  copy,
  move,
  upload,
  download,
  restore,
  sync,
  pin;

  /// Whether the engine can pause it. A restore, a sync and a kept copy run to
  /// the end or are cancelled.
  bool get canPause => switch (this) {
    copy || move || upload || download => true,
    restore || sync || pin => false,
  };

  static TransferKind fromWire(String wire) => switch (wire) {
    'move' => TransferKind.move,
    'upload' => TransferKind.upload,
    'download' => TransferKind.download,
    'restore' => TransferKind.restore,
    'sync' => TransferKind.sync,
    'pin' => TransferKind.pin,
    _ => TransferKind.copy,
  };
}

/// State of a transfer job (engine state machine).
enum TransferState {
  queued,
  running,
  paused,
  needsAnswer,
  done,
  failed,
  cancelled;

  static TransferState fromWire(String wire) => switch (wire) {
    'running' => TransferState.running,
    'paused' => TransferState.paused,
    'needs_answer' => TransferState.needsAnswer,
    'done' => TransferState.done,
    'failed' => TransferState.failed,
    'cancelled' => TransferState.cancelled,
    _ => TransferState.queued,
  };

  /// Finished, one way or another. The job may have changed folders.
  bool get isEnded => !isActive;

  /// Still waiting for work, paused, or stopped at a clash.
  bool get isActive =>
      this == queued ||
      this == running ||
      this == paused ||
      this == needsAnswer;
}

/// The name clash a job stopped at. [more] counts later files in the same
/// job that also clash.
class TransferClash {
  const TransferClash({
    required this.name,
    required this.target,
    required this.sourceSize,
    required this.targetSize,
    this.more = 0,
    this.replaceLosesOld = true,
  });

  factory TransferClash.fromJson(Map<String, dynamic> json) => TransferClash(
    name: json['name'] as String? ?? '',
    target: json['target'] as String? ?? '',
    sourceSize: (json['source_size'] as num?)?.toInt() ?? 0,
    targetSize: (json['target_size'] as num?)?.toInt() ?? 0,
    more: (json['more'] as num?)?.toInt() ?? 0,
    replaceLosesOld: json['replace_loses_old'] != false,
  );

  final String name;

  /// Destination item ID of the file already there.
  final String target;
  final int sourceSize;
  final int targetSize;

  /// Later files in this job that also clash.
  final int more;

  /// Whether Replace deletes the old item for good. Also true while the engine
  /// cannot tell, because the destination cannot be opened.
  final bool replaceLosesOld;

  Object get _fields =>
      (name, target, sourceSize, targetSize, more, replaceLosesOld);

  @override
  bool operator ==(Object other) =>
      other is TransferClash && other._fields == _fields;

  @override
  int get hashCode => _fields.hashCode;
}

/// One transfer job as `TransfersList` sends it.
class TransferJob {
  const TransferJob({
    required this.id,
    required this.kind,
    required this.source,
    required this.dest,
    required this.state,
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.itemsDone = 0,
    this.itemsTotal = 0,
    this.current = '',
    this.clash,
    this.errorCode = '',
    this.errorMessage = '',
    this.skippedLinks = 0,
    this.skippedOwnFolders = 0,
    this.skippedItems = 0,
    this.waiting = false,
  });

  factory TransferJob.fromJson(Map<String, dynamic> json) {
    final clash = json['clash'];
    return TransferJob(
      id: json['id'] as String,
      kind: TransferKind.fromWire(json['kind'] as String? ?? ''),
      source: json['source'] as String? ?? '',
      dest: json['dest'] as String? ?? '',
      state: TransferState.fromWire(json['state'] as String? ?? ''),
      bytesDone: (json['bytes_done'] as num?)?.toInt() ?? 0,
      bytesTotal: (json['bytes_total'] as num?)?.toInt() ?? 0,
      itemsDone: (json['items_done'] as num?)?.toInt() ?? 0,
      itemsTotal: (json['items_total'] as num?)?.toInt() ?? 0,
      current: json['current'] as String? ?? '',
      clash: clash is Map
          ? TransferClash.fromJson(Map<String, dynamic>.from(clash))
          : null,
      errorCode: json['error_code'] as String? ?? '',
      errorMessage: json['error_message'] as String? ?? '',
      skippedLinks: (json['skipped_links'] as num?)?.toInt() ?? 0,
      skippedOwnFolders: (json['skipped_own_folders'] as num?)?.toInt() ?? 0,
      skippedItems: (json['skipped_items'] as num?)?.toInt() ?? 0,
      waiting: json['waiting'] == true,
    );
  }

  final String id;
  final TransferKind kind;
  final String source;
  final String dest;
  final TransferState state;
  final int bytesDone;
  final int bytesTotal;
  final int itemsDone;
  final int itemsTotal;
  final String current;
  final TransferClash? clash;
  final String errorCode;
  final String errorMessage;

  /// Symbolic links left out because the destination cannot hold links.
  final int skippedLinks;

  /// Syncter's own folders an upload left out.
  final int skippedOwnFolders;

  /// Items left out because they could not be read, or are not files.
  final int skippedItems;

  /// Whether a queued job waits for the vault, the account or a folder to open.
  final bool waiting;

  /// Progress 0..1: bytes when known, otherwise files. Null when neither
  /// total is known yet.
  double? get fraction {
    if (bytesTotal > 0) return (bytesDone / bytesTotal).clamp(0.0, 1.0);
    if (itemsTotal > 0) return (itemsDone / itemsTotal).clamp(0.0, 1.0);
    return null;
  }

  /// Whether this job may have changed what the folder [folderId] shows. A
  /// failed or cancelled job counts too: it may have done a part.
  bool touches(String folderId) {
    final folder = locationKey(folderId);
    bool inside(String? parent) =>
        parent != null && (folder == parent || folder.startsWith('$parent/'));
    final target = locationKey(dest);
    return switch (kind) {
      TransferKind.sync =>
        isPairLocationId(folder) && pairIdOf(folder) == pairIdOf(source),
      TransferKind.pin =>
        folder == parentLocationKey(source) || inside(locationKey(source)),
      _ =>
        folder == target ||
            inside('$target/$sourceName') ||
            (kind == TransferKind.move &&
                (folder == parentLocationKey(source) ||
                    inside(locationKey(source)))),
    };
  }

  /// Name of the source item: its last path segment, decoded.
  String get sourceName => locationName(source);

  Object get _fields => (
    id,
    kind,
    source,
    dest,
    state,
    bytesDone,
    bytesTotal,
    itemsDone,
    itemsTotal,
    current,
    clash,
    errorCode,
    errorMessage,
    skippedLinks,
    skippedOwnFolders,
    skippedItems,
    waiting,
  );

  @override
  bool operator ==(Object other) =>
      other is TransferJob && other._fields == _fields;

  @override
  int get hashCode => _fields.hashCode;
}

/// Counts for the Transfers header and the places sub-line.
class TransferCounts {
  const TransferCounts({
    this.running = 0,
    this.waiting = 0,
    this.paused = 0,
    this.failed = 0,
  });

  factory TransferCounts.of(Iterable<TransferJob> jobs) {
    var running = 0;
    var waiting = 0;
    var paused = 0;
    var failed = 0;
    for (final job in jobs) {
      switch (job.state) {
        case TransferState.running:
          running++;
        case TransferState.queued:
          waiting++;
        case TransferState.paused:
          paused++;
        case TransferState.failed:
          failed++;
        case TransferState.needsAnswer:
          waiting++;
        case TransferState.done:
        case TransferState.cancelled:
          break;
      }
    }
    return TransferCounts(
      running: running,
      waiting: waiting,
      paused: paused,
      failed: failed,
    );
  }

  final int running;
  final int waiting;
  final int paused;
  final int failed;

  /// "1 running · 1 waiting · 2 paused · 1 failed", or "Nothing running".
  String get headerLine {
    final parts = [
      if (running > 0) '$running running',
      if (waiting > 0) '$waiting waiting',
      if (paused > 0) '$paused paused',
      if (failed > 0) '$failed failed',
    ];
    return parts.isEmpty ? 'Nothing running' : parts.join(' · ');
  }

  /// The places sub-line: "2 running", or "Nothing running".
  String get placeLine => running > 0 ? '$running running' : 'Nothing running';
}
