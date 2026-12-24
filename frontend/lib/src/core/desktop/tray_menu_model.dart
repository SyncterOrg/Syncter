import '../ffi/scheduler.dart';

/// Which menu the tray shows. A change of kind rebuilds the native menu;
/// progress within one kind only relabels its items.
enum TrayStateKind {
  idle,
  backingUp,
  paused,
  queued,
  stopped,
  failed,
  folderSync,
  maintenance,
  locked,
  noBackups,
}

enum TrayActionKind {
  backUpNow,
  pauseAll,
  resumeAll,
  pauseJob,
  cancelJob,
  chooseFolder,
  createBackup,
  unlock,
  openSyncter,
  openActivity,
  openSettings,
  quit,
}

/// One row of the tray menu. Status rows are disabled labels; action rows
/// call the shell; separators draw a rule.
class TrayMenuEntry {
  const TrayMenuEntry._({
    required this.key,
    this.label = '',
    this.action,
    this.targetId,
    this.isSeparator = false,
  });

  factory TrayMenuEntry.status(String key, String label) =>
      TrayMenuEntry._(key: key, label: label);

  factory TrayMenuEntry.action(
    TrayActionKind action,
    String label, {
    String? targetId,
  }) => TrayMenuEntry._(
    key: 'action:${action.name}:${targetId ?? ''}',
    label: label,
    action: action,
    targetId: targetId,
  );

  const TrayMenuEntry.separator() : this._(key: 'separator', isSeparator: true);

  final String key;
  final String label;
  final TrayActionKind? action;
  final String? targetId;
  final bool isSeparator;

  bool get isStatus => action == null && !isSeparator;
}

/// The tray menu and tooltip for one scheduler snapshot.
class TrayMenuModel {
  const TrayMenuModel({
    required this.kind,
    required this.entries,
    required this.tooltip,
    this.percentTitle,
  });

  final TrayStateKind kind;
  final List<TrayMenuEntry> entries;
  final String tooltip;

  /// Text beside the icon while a backup runs. macOS shows it; other systems
  /// get a blue dot instead, so they ignore it.
  final String? percentTitle;

  /// Equal keys mean the native menu keeps its items and only relabels them.
  String get structureKey => [
    kind.name,
    for (final entry in entries)
      if (entry.action != null) '${entry.action!.name}:${entry.targetId ?? ''}',
  ].join('|');

  String get statusLine => _statusText(0);
  String get detailLine => _statusText(1);

  String _statusText(int index) {
    final rows = entries.where((entry) => entry.isStatus).toList();
    return index < rows.length ? rows[index].label : '';
  }
}

final _tailEntries = <TrayMenuEntry>[
  TrayMenuEntry.action(TrayActionKind.openSyncter, 'Open Syncter'),
  TrayMenuEntry.action(TrayActionKind.openSettings, 'Settings…'),
  TrayMenuEntry.separator(),
  TrayMenuEntry.action(TrayActionKind.quit, 'Quit Syncter'),
];

/// Builds the tray menu for [state]. A null state means the scheduler has not
/// started yet, which reads as idle. [failing] names the backups whose last run
/// failed.
TrayMenuModel buildTrayMenu(
  SchedulerState? state, {
  required bool hasBackups,
  List<String> failing = const [],
}) {
  final active = state?.active;
  final paused = state?.paused ?? const <SchedulerJobSummary>[];
  final queued = state?.queued ?? const <SchedulerJobSummary>[];
  final locked =
      state != null &&
      !state.vault.unlocked &&
      state.vault.reason == 'vault_locked';

  if (locked) {
    return _model(
      TrayStateKind.locked,
      'Backups wait for your password',
      'Unlock Syncter to go on',
      'Syncter — Vault locked',
      [TrayMenuEntry.action(TrayActionKind.unlock, 'Unlock…')],
    );
  }
  if (state != null && state.permissionBlocked) {
    return _model(
      TrayStateKind.stopped,
      'Backup stopped',
      'Syncter can’t read a folder',
      'Syncter — File access is off',
      [
        TrayMenuEntry.action(
          TrayActionKind.chooseFolder,
          'Choose the folder again',
        ),
        TrayMenuEntry.action(TrayActionKind.pauseAll, 'Pause backups'),
      ],
    );
  }
  if (active != null && active.isBackup && !active.paused) {
    final percent = (active.progress * 100).round();
    final title = active.title.isEmpty ? 'backup' : active.title;
    return TrayMenuModel(
      kind: TrayStateKind.backingUp,
      tooltip: 'Syncter — Backing up $percent%',
      percentTitle: '$percent%',
      entries: [
        TrayMenuEntry.status('status', 'Backing up $title · $percent%'),
        TrayMenuEntry.status('detail', _progressDetail(active)),
        const TrayMenuEntry.separator(),
        TrayMenuEntry.action(
          TrayActionKind.pauseJob,
          'Pause',
          targetId: active.jobId,
        ),
        TrayMenuEntry.action(
          TrayActionKind.cancelJob,
          'Cancel backup',
          targetId: active.jobId,
        ),
        ..._tailEntries,
      ],
    );
  }
  if (active != null && active.isFolderSync) {
    return _model(
      TrayStateKind.folderSync,
      'Folder sync · ${active.title}',
      'Running now',
      'Syncter — Folder sync running',
      [
        TrayMenuEntry.action(
          TrayActionKind.cancelJob,
          'Cancel sync',
          targetId: active.jobId,
        ),
      ],
    );
  }
  if (active != null && active.isMaintenance) {
    return _model(
      TrayStateKind.maintenance,
      active.title,
      'Running now',
      'Syncter — Maintenance running',
      [
        TrayMenuEntry.action(
          TrayActionKind.cancelJob,
          'Cancel',
          targetId: active.jobId,
        ),
      ],
    );
  }
  if (paused.isNotEmpty || (active != null && active.paused)) {
    final name = paused.isNotEmpty
        ? paused.first.repositoryName
        : active?.title;
    final detail = paused.length > 1
        ? '${paused.length} backups paused'
        : (name == null || name.isEmpty ? 'Paused' : name);
    return _model(
      TrayStateKind.paused,
      'Backups are paused',
      detail,
      'Syncter — Backup paused',
      [
        TrayMenuEntry.action(TrayActionKind.backUpNow, 'Back up now'),
        TrayMenuEntry.action(TrayActionKind.resumeAll, 'Resume backups'),
      ],
    );
  }
  if (queued.isNotEmpty) {
    final first = queued.first.repositoryName;
    return _model(
      TrayStateKind.queued,
      queued.length == 1
          ? 'Waiting to back up ${first.isEmpty ? 'a backup' : first}'
          : '${queued.length} backups queued',
      'Starts when the backup slot is free',
      'Syncter — Backup queued',
      const [],
    );
  }
  if (!hasBackups) {
    return _model(
      TrayStateKind.noBackups,
      'No backups yet',
      'Nothing is protected',
      'Syncter',
      [TrayMenuEntry.action(TrayActionKind.createBackup, 'Create a backup…')],
    );
  }
  if (failing.isNotEmpty) {
    return _model(
      TrayStateKind.failed,
      failing.length == 1
          ? 'A backup needs attention'
          : '${failing.length} backups need attention',
      'Last backup failed: ${failing.first}',
      'Syncter — A backup failed',
      [
        TrayMenuEntry.action(TrayActionKind.openActivity, 'See what happened'),
        TrayMenuEntry.action(TrayActionKind.backUpNow, 'Back up now'),
        TrayMenuEntry.action(TrayActionKind.pauseAll, 'Pause backups'),
      ],
    );
  }
  return _model(
    TrayStateKind.idle,
    'Syncter is running',
    'Backups run on schedule',
    'Syncter',
    [
      TrayMenuEntry.action(TrayActionKind.backUpNow, 'Back up now'),
      TrayMenuEntry.action(TrayActionKind.pauseAll, 'Pause backups'),
    ],
  );
}

TrayMenuModel _model(
  TrayStateKind kind,
  String status,
  String detail,
  String tooltip,
  List<TrayMenuEntry> actions,
) {
  return TrayMenuModel(
    kind: kind,
    tooltip: tooltip,
    entries: [
      TrayMenuEntry.status('status', status),
      TrayMenuEntry.status('detail', detail),
      const TrayMenuEntry.separator(),
      ...actions,
      if (actions.isNotEmpty) const TrayMenuEntry.separator(),
      ..._tailEntries,
    ],
  );
}

String _progressDetail(SchedulerActive active) {
  if (active.filesTotal > 0) {
    return '${_count(active.filesDone)} of ${_count(active.filesTotal)} files';
  }
  return 'Working';
}

String _count(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
