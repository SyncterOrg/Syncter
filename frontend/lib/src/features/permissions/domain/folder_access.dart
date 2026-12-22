/// State of access to one saved folder.
///
/// [stale] and [moved] mean the platform resolved the bookmark but it needed
/// refreshing (the refreshed bookmark is returned with the status). [gone],
/// [denied] and [missing] need the user to choose the folder again.
enum FolderAccessState { ok, stale, moved, gone, denied, missing, notNeeded }

/// Immutable status for one folder path.
class FolderAccessStatus {
  const FolderAccessStatus({
    required this.path,
    required this.state,
    this.resolvedPath,
    this.bookmark,
    this.needsRepick,
  });

  const FolderAccessStatus.notNeeded(String path)
    : this(path: path, state: FolderAccessState.notNeeded, needsRepick: false);

  /// The path stored in Syncter (the backup source, destination, and so on).
  final String path;

  final FolderAccessState state;

  /// Where the folder is now, which can differ from [path] after a move.
  final String? resolvedPath;

  /// Refreshed bookmark data when the platform renewed one.
  final String? bookmark;

  /// True when the user must choose the folder again.
  ///
  /// On macOS a stale or moved bookmark that resolved was refreshed and stays
  /// usable; on iOS a stale bookmark means access ended and needs a new pick.
  /// Passed explicitly because [state] alone differs by platform.
  final bool? needsRepick;

  String get effectivePath =>
      (resolvedPath == null || resolvedPath!.isEmpty) ? path : resolvedPath!;

  bool get isUsable =>
      !(needsRepick ??
          (state == FolderAccessState.gone ||
              state == FolderAccessState.denied ||
              state == FolderAccessState.missing ||
              state == FolderAccessState.stale));

  bool get needsRenewal => !isUsable;

  bool get moved => state == FolderAccessState.moved;

  @override
  bool operator ==(Object other) =>
      other is FolderAccessStatus &&
      other.path == path &&
      other.state == state &&
      other.resolvedPath == resolvedPath &&
      other.bookmark == bookmark &&
      other.needsRepick == needsRepick;

  @override
  int get hashCode =>
      Object.hash(path, state, resolvedPath, bookmark, needsRepick);

  @override
  String toString() => 'FolderAccessStatus($path, $state)';
}

/// Progress of iCloud placeholder downloads before a backup reads a folder.
class IcloudDownloadProgress {
  const IcloudDownloadProgress({
    required this.downloaded,
    required this.total,
    this.currentPath = '',
    this.finished = false,
  });

  final int downloaded;
  final int total;
  final String currentPath;
  final bool finished;

  @override
  String toString() =>
      'IcloudDownloadProgress($downloaded/$total, finished: $finished)';
}

/// Result of preparing iCloud files for a backup.
class IcloudDownloadResult {
  const IcloudDownloadResult({
    required this.total,
    required this.downloaded,
    required this.failedPaths,
    required this.cancelled,
  });

  const IcloudDownloadResult.none()
    : this(total: 0, downloaded: 0, failedPaths: const [], cancelled: false);

  final int total;
  final int downloaded;

  /// Paths whose download failed; the engine lists these as skipped.
  final List<String> failedPaths;
  final bool cancelled;
}

/// State exposed by [IcloudDownloadController] while and after downloading.
class IcloudDownloadState {
  const IcloudDownloadState({
    this.running = false,
    this.downloaded = 0,
    this.total = 0,
    this.currentPath = '',
    this.failedPaths = const [],
    this.cancelled = false,
    this.finished = false,
  });

  const IcloudDownloadState.idle() : this();

  final bool running;
  final int downloaded;
  final int total;
  final String currentPath;
  final List<String> failedPaths;
  final bool cancelled;
  final bool finished;

  IcloudDownloadState copyWith({
    bool? running,
    int? downloaded,
    int? total,
    String? currentPath,
    List<String>? failedPaths,
    bool? cancelled,
    bool? finished,
  }) => IcloudDownloadState(
    running: running ?? this.running,
    downloaded: downloaded ?? this.downloaded,
    total: total ?? this.total,
    currentPath: currentPath ?? this.currentPath,
    failedPaths: failedPaths ?? this.failedPaths,
    cancelled: cancelled ?? this.cancelled,
    finished: finished ?? this.finished,
  );

  /// Whether every iCloud file was downloaded and the backup can go on.
  bool get isReady => !running && !cancelled && failedPaths.isEmpty && finished;

  bool get hasFailedFiles => failedPaths.isNotEmpty;
}
