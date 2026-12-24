import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/desktop/tray_menu_model.dart';
import 'package:syncter/src/core/ffi/scheduler.dart';

SchedulerActive _active({
  String kind = 'backup',
  String jobId = 'job-1',
  String title = 'MacBook Pro',
  double progress = 0,
  int filesDone = 0,
  int filesTotal = 0,
  bool paused = false,
}) {
  return SchedulerActive(
    kind: kind,
    jobId: jobId,
    pairId: '',
    repositoryId: 'repo-1',
    title: title,
    status: paused ? 'paused' : 'active',
    progress: progress,
    filesDone: filesDone,
    filesTotal: filesTotal,
    bytesDone: 0,
    bytesTotal: 0,
    paused: paused,
  );
}

SchedulerJobSummary _job(String id, {String name = 'Work'}) {
  return SchedulerJobSummary(
    jobId: id,
    repositoryId: 'repo-$id',
    repositoryName: name,
    triggerType: 'scheduled',
    status: 'queued',
    progress: 0,
    createdAt: 1,
    errorMessage: '',
  );
}

SchedulerState _state({
  SchedulerActive? active,
  List<SchedulerJobSummary> queued = const [],
  List<SchedulerJobSummary> paused = const [],
  SchedulerVaultState vault = const SchedulerVaultState(
    unlocked: true,
    reason: '',
  ),
  bool permissionBlocked = false,
}) {
  return SchedulerState(
    running: true,
    lease: 'held',
    vault: vault,
    active: active,
    queued: queued,
    paused: paused,
    permissionBlocked: permissionBlocked,
    lastError: '',
  );
}

List<String> _actions(TrayMenuModel model) => [
  for (final entry in model.entries)
    if (entry.action != null) entry.label,
];

void main() {
  test('no scheduler state reads as idle with the backup actions', () {
    final model = buildTrayMenu(null, hasBackups: true);

    expect(model.kind, TrayStateKind.idle);
    expect(model.statusLine, 'Syncter is running');
    expect(model.tooltip, 'Syncter');
    expect(model.percentTitle, isNull);
    expect(_actions(model), [
      'Back up now',
      'Pause backups',
      'Open Syncter',
      'Settings…',
      'Quit Syncter',
    ]);
  });

  test('no backups offers only Create a backup under the tail', () {
    final model = buildTrayMenu(null, hasBackups: false);

    expect(model.kind, TrayStateKind.noBackups);
    expect(model.statusLine, 'No backups yet');
    expect(model.detailLine, 'Nothing is protected');
    expect(_actions(model).first, 'Create a backup…');
  });

  test('a failed backup stays visible until it works again', () {
    final model = buildTrayMenu(
      _state(),
      hasBackups: true,
      failing: const ['Photos'],
    );

    expect(model.kind, TrayStateKind.failed);
    expect(model.statusLine, 'A backup needs attention');
    expect(model.detailLine, 'Last backup failed: Photos');
    expect(model.tooltip, 'Syncter — A backup failed');
    expect(_actions(model).take(2), ['See what happened', 'Back up now']);

    expect(
      buildTrayMenu(
        _state(),
        hasBackups: true,
        failing: const ['Photos', 'Work'],
      ).statusLine,
      '2 backups need attention',
    );
    expect(
      buildTrayMenu(
        _state(active: _active()),
        hasBackups: true,
        failing: const ['Photos'],
      ).kind,
      TrayStateKind.backingUp,
    );
  });

  test('locked vault asks for the password and offers Unlock', () {
    final model = buildTrayMenu(
      _state(
        vault: const SchedulerVaultState(
          unlocked: false,
          reason: 'vault_locked',
        ),
      ),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.locked);
    expect(model.statusLine, 'Backups wait for your password');
    expect(model.detailLine, 'Unlock Syncter to go on');
    expect(model.tooltip, 'Syncter — Vault locked');
    expect(_actions(model).first, 'Unlock…');
  });

  test('a running backup shows percent, files, pause and cancel', () {
    final model = buildTrayMenu(
      _state(active: _active(progress: 0.62, filesDone: 732, filesTotal: 1180)),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.backingUp);
    expect(model.statusLine, 'Backing up MacBook Pro · 62%');
    expect(model.detailLine, '732 of 1,180 files');
    expect(model.tooltip, 'Syncter — Backing up 62%');
    expect(model.percentTitle, '62%');
    expect(_actions(model).take(2), ['Pause', 'Cancel backup']);
    final cancel = model.entries.firstWhere(
      (entry) => entry.action == TrayActionKind.cancelJob,
    );
    expect(cancel.targetId, 'job-1');
  });

  test('a paused backup shows the paused state and Resume', () {
    final model = buildTrayMenu(
      _state(paused: [_job('job-2', name: 'Photos')]),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.paused);
    expect(model.statusLine, 'Backups are paused');
    expect(model.detailLine, 'Photos');
    expect(model.tooltip, 'Syncter — Backup paused');
    expect(_actions(model).take(2), ['Back up now', 'Resume backups']);
  });

  test('several paused backups count in the detail line', () {
    final model = buildTrayMenu(
      _state(paused: [_job('a'), _job('b')]),
      hasBackups: true,
    );

    expect(model.detailLine, '2 backups paused');
  });

  test('a folder sync shows its pair and Cancel sync', () {
    final model = buildTrayMenu(
      _state(
        active: _active(kind: 'folderSync', jobId: 'run-9', title: 'Edits'),
      ),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.folderSync);
    expect(model.statusLine, 'Folder sync · Edits');
    expect(_actions(model).first, 'Cancel sync');
    expect(model.entries.firstWhere((e) => e.action != null).targetId, 'run-9');
  });

  test('a maintenance run offers Cancel', () {
    final model = buildTrayMenu(
      _state(
        active: _active(
          kind: 'maintenance',
          jobId: 'maintenance:repo-1',
          title: 'Checking Work',
        ),
      ),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.maintenance);
    expect(model.statusLine, 'Checking Work');
    expect(_actions(model).first, 'Cancel');
  });

  test('a queued backup names the first repository', () {
    final model = buildTrayMenu(
      _state(queued: [_job('q1', name: 'Work')]),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.queued);
    expect(model.statusLine, 'Waiting to back up Work');
    expect(_actions(model), ['Open Syncter', 'Settings…', 'Quit Syncter']);
  });

  test('blocked permission reads as a stopped backup', () {
    final model = buildTrayMenu(
      _state(permissionBlocked: true),
      hasBackups: true,
    );

    expect(model.kind, TrayStateKind.stopped);
    expect(model.statusLine, 'Backup stopped');
    expect(model.tooltip, 'Syncter — File access is off');
    expect(_actions(model).first, 'Choose the folder again');
  });

  test(
    'progress changes keep the structure so the menu is only relabelled',
    () {
      final early = buildTrayMenu(
        _state(active: _active(progress: 0.1, filesDone: 1, filesTotal: 10)),
        hasBackups: true,
      );
      final later = buildTrayMenu(
        _state(active: _active(progress: 0.9, filesDone: 9, filesTotal: 10)),
        hasBackups: true,
      );
      final idle = buildTrayMenu(null, hasBackups: true);

      expect(later.structureKey, early.structureKey);
      expect(later.statusLine, isNot(early.statusLine));
      expect(idle.structureKey, isNot(early.structureKey));
    },
  );
}
