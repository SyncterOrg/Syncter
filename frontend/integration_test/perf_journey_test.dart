import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncter/main.dart' as app;
import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/core/widgets/quiet_ui.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/connections/data/connection_service.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/setup/presentation/repository_create_screen.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';

import 'support/temp_app_data.dart';
import 'support/vault_bootstrap.dart';

/// App-driven performance journey against a real remote.
///
/// Drives the real app UI (no fakes except the native folder dialog) through
/// the actions a user takes, and times each one until its result is on
/// screen: add a backup location, first backup, back up again, open the
/// Files tab, browse, open a file, download a folder's files, back up
/// changes, folder sync, clean up. Run it through tool/perf/app_perf.sh,
/// which passes the remote with --dart-define and collects the timings.
///
/// Google Drive and OneDrive sign in through the app itself (its sync server
/// and browser consent); later runs reuse the connection that sign-in saved.
const _target = String.fromEnvironment(
  'PERF_TARGET',
); // s3 | sftp | google | onedrive
const _s3Url = String.fromEnvironment('PERF_S3_URL');
const _s3Region = String.fromEnvironment('PERF_S3_REGION');
const _s3Key = String.fromEnvironment('PERF_S3_KEY');
const _s3Secret = String.fromEnvironment('PERF_S3_SECRET');
const _s3Bucket = String.fromEnvironment('PERF_S3_BUCKET');
const _sftpHost = String.fromEnvironment('PERF_SFTP_HOST');
const _sftpPort = String.fromEnvironment('PERF_SFTP_PORT', defaultValue: '22');
const _sftpUser = String.fromEnvironment('PERF_SFTP_USER');
const _sftpPass = String.fromEnvironment('PERF_SFTP_PASS');
const _sftpRoot = String.fromEnvironment('PERF_SFTP_ROOT', defaultValue: '');
const _syncServerUrl = String.fromEnvironment('SYNC_SERVER_URL');
const _smallFiles = int.fromEnvironment('PERF_SMALL_FILES', defaultValue: 1500);
const _largeMiB = int.fromEnvironment('PERF_LARGE_MIB', defaultValue: 8);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final timings = <Map<String, Object?>>[];

  Future<T> measure<T>(String step, Future<T> Function() action) async {
    final watch = Stopwatch()..start();
    final result = await action();
    final ms = watch.elapsedMilliseconds;
    timings.add({'step': step, 'ms': ms});
    // debugPrint is throttled and drops its backlog when the app exits.
    // ignore: avoid_print
    print('[Perf] step="$step" ms=$ms');
    return result;
  }

  testWidgets('perf journey ($_target)', (tester) async {
    if (!const ['s3', 'sftp', 'google', 'onedrive'].contains(_target)) {
      markTestSkipped('Run through tool/perf/app_perf.sh (PERF_TARGET unset).');
      return;
    }
    final runId = 'perf-app-${DateTime.now().millisecondsSinceEpoch}';
    await useTemporaryAppData();
    final temp = await getTemporaryDirectory();
    // The sandboxed macOS app can only read its own container, so the
    // dataset lives there; the fake folder dialog hands it to the app.
    final dataset = Directory('${temp.path}/$runId/Data');
    final bytes = await _makeDataset(dataset);
    FilePickerPlatform.instance = _FolderPicker(dataset.path);
    // debugPrint is throttled and drops its backlog when the app exits.
    // ignore: avoid_print
    print('[Perf] dataset files=${_smallFiles + 2} bytes=$bytes');

    await measure('launch: app to unlocked shell', () async {
      await app.main();
      await tester.pump();
      await ensureIntegrationVault(tester);
    });
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MyApp)),
    );
    final phases = _PhaseRecorder(container);
    final cloudDrive = _target == 'google' || _target == 'onedrive';
    if (_syncServerUrl.isNotEmpty) {
      // A session saved by an earlier run may name another server.
      final client = container.read(syncClientServiceProvider);
      if (await client.getServerUrl() != _syncServerUrl) {
        await client.setServerUrl(_syncServerUrl);
      }
    }
    final configs = container.read(repositoryConfigServiceProvider);
    final pairs = container.read(syncPairServiceProvider);
    try {
      // ── Add a backup location on the real remote ──────────────────────────
      final saved = cloudDrive
          ? [
              for (final c
                  in await container
                      .read(connectionServiceProvider)
                      .getConnectionsByProvider(_target))
                // perf-* were injected by older harness versions.
                if (!c.id.startsWith('perf-')) c,
            ]
          : <Connection>[];
      saved.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (saved.isNotEmpty) {
        // Signed in through the app on an earlier run: open the create
        // screen the app opens right after a sign-in.
        await _openTab(tester, 'Backup');
        unawaited(
          backupNavigatorKey.currentState!.push(
            PageRouteBuilder<void>(
              pageBuilder: (_, _, _) =>
                  RepositoryCreateScreen(connection: saved.first),
            ),
          ),
        );
        await _waitFor(tester, find.byKey(AppTestKeys.repositoryPath));
      } else {
        if (find.text('Set up your first backup').evaluate().isNotEmpty) {
          await _tap(tester, find.text('Connect'));
        } else {
          await _openTab(tester, 'Backup'); // the app reopens the last tab
          // The Backup header keeps Add location in its ⋯ menu.
          final add = find.byKey(AppTestKeys.addRepository);
          if (add.evaluate().isNotEmpty) {
            await _tap(tester, add);
          } else {
            await _tap(tester, find.byTooltip('More'));
            await _tap(tester, find.text('Add location'));
          }
          await _tap(tester, find.text('Cloud or remote storage'));
        }
        await _tap(tester, find.byKey(AppTestKeys.provider(_target)));
        if (cloudDrive) {
          // ignore: avoid_print
          print('[Perf] approve the $_target sign-in in the browser');
          await measure(
            'connect: sign in (includes browser consent)',
            () async {
              await _tap(tester, find.byKey(AppTestKeys.connectionSubmit));
              await _waitFor(
                tester,
                find.byKey(AppTestKeys.repositoryPath),
                timeout: const Duration(minutes: 10),
              );
            },
          );
        } else {
          if (_target == 's3') {
            await _tap(
              tester,
              find.byKey(AppTestKeys.connectionField('s3-provider')),
            );
            await _tap(tester, find.text('Other compatible').last);
            await _enter(tester, 'url', _s3Url);
            await _enter(tester, 'region', _s3Region);
            await _enter(tester, 'access-key', _s3Key);
            await _enter(tester, 'secret-key', _s3Secret);
          } else {
            await _enter(tester, 'host', _sftpHost);
            await _enter(tester, 'port', _sftpPort);
            await _enter(tester, 'username', _sftpUser);
            await _enter(tester, 'password', _sftpPass);
          }
          await measure('connect: test remote credentials', () async {
            await _tap(tester, find.byKey(AppTestKeys.connectionSubmit));
            await _waitFor(tester, find.byKey(AppTestKeys.repositoryPath));
          });
        }
      }
      final repoPath = cloudDrive
          ? runId // a folder name; the drive root is picked below
          : _target == 's3'
          ? '$_s3Bucket/$runId'
          : (_sftpRoot.isEmpty ? runId : '$_sftpRoot/$runId');
      await enterTextReliably(
        tester,
        find.byKey(AppTestKeys.repositoryPath),
        repoPath,
      );
      final firstRunPlan = find.text('What should we back up?');
      // The row in "Your backups" (other text names the location too: the
      // setup progress, or the latest version, which opens Files).
      final locationRow = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.button == true &&
            (w.properties.label ?? '').startsWith('Open ') &&
            (w.properties.label ?? '').contains(runId),
        description: 'location row',
      );
      await measure('add location: create backup', () async {
        await _tap(tester, find.byKey(AppTestKeys.repositoryCreate));
        if (cloudDrive) {
          await _waitFor(
            tester,
            find.text('Choose a folder'),
            timeout: const Duration(minutes: 2),
          );
          await _tap(tester, find.text('Root (top level)'));
        }
        // Done when the first-run plan shows, or the location is saved and
        // the setup screens have closed.
        final deadline = DateTime.now().add(const Duration(minutes: 3));
        var polled = DateTime.now();
        while (firstRunPlan.evaluate().isEmpty) {
          if (DateTime.now().isAfter(deadline)) {
            fail('Adding the location did not finish in time.');
          }
          await tester.pump(const Duration(milliseconds: 16));
          if (DateTime.now().difference(polled).inMilliseconds < 100) continue;
          polled = DateTime.now();
          final setupOpen =
              find.byKey(AppTestKeys.repositoryPath).evaluate().isNotEmpty ||
              find.text('Choose a folder').evaluate().isNotEmpty;
          if (!setupOpen &&
              (await configs.getRepositories()).any(
                (r) => r.path.contains(runId),
              )) {
            break;
          }
        }
      });

      // ── First backup: pick the folder in the backup plan ──────────────────
      if (firstRunPlan.evaluate().isEmpty) {
        // Opening the row selects the location; back on the list, its panel
        // offers the backup plan.
        await _openTab(tester, 'Backup');
        await _scrollTo(tester, locationRow);
        await _tap(tester, locationRow);
        final detail = find.byType(RepositoryDetailScreen);
        await _waitFor(tester, detail);
        await _tap(
          tester,
          find.descendant(of: detail, matching: find.byType(QuietBackRow)),
        );
        await _waitFor(tester, detail, gone: true);
        await _tap(
          tester,
          find.text('CHOOSE WHAT TO BACK UP'),
        );
      }
      await _tap(tester, find.text('ADD A FOLDER'));
      await _waitFor(tester, find.textContaining(runId));
      if (find.text('CONTINUE').evaluate().isNotEmpty) {
        await _tap(tester, find.text('CONTINUE'));
      }
      final start = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data == 'START FIRST BACKUP' ||
                w.data == 'SAVE AND BACK UP NOW'),
        description: 'start backup button',
      );
      await _waitFor(tester, start);
      phases.reset();
      await measure('backup: first (tap to done)', () async {
        await _tap(tester, start);
        await _waitForJob(tester, container, count: 1);
      });
      timings.addAll(phases.take('backup: first'));

      // ── Back up again with nothing changed ────────────────────────────────
      await _openTab(tester, 'Backup');
      await _waitFor(tester, find.text('BACK UP NOW'));
      phases.reset();
      await measure('backup: unchanged (tap to done)', () async {
        await _tap(tester, find.text('BACK UP NOW'));
        await _waitForJob(tester, container, count: 2);
      });
      timings.addAll(phases.take('backup: unchanged'));

      // ── Files tab: versions, browse, open ─────────────────────────────────
      await _waitForMessages(tester); // not part of opening the tab
      await measure('files: open tab to file list', () async {
        await _openTab(tester, 'Files');
        await _waitFor(
          tester,
          find.text('dir000'),
          timeout: const Duration(minutes: 2),
        );
      });
      await measure('files: open folder', () async {
        await _tap(tester, find.text('dir000'));
        await _waitFor(tester, find.text('sub0'));
      });
      await measure('files: open subfolder', () async {
        await _tap(tester, find.text('sub0'));
        await _waitFor(tester, find.text('doc00000.bin'));
      });
      await _tap(tester, find.text('Data')); // breadcrumb back to the root
      // Lists build lazily: scroll the entry into view first.
      await _scrollTo(tester, find.text('media'));
      await _tap(tester, find.text('media'));
      await _waitFor(tester, find.text('photo0.jpg'));
      await measure(
        'files: open ${_largeMiB}MiB image (download + preview)',
        () async {
          await _tap(tester, find.text('photo0.jpg'));
          await _waitFor(
            tester,
            find.byType(Image),
            timeout: const Duration(minutes: 3),
          );
        },
      );
      await _tap(tester, find.byTooltip('Close'));

      // ── Download a folder's files (restore) ───────────────────────────────
      await _tap(tester, find.text('Data'));
      await _tap(tester, find.text('dir000'));
      await _tap(tester, find.text('sub0'));
      await _waitFor(tester, find.text('doc00000.bin'));
      // Mosaic cards open on tap only; selecting takes the List view and a
      // long press.
      await _setFilesLayout(tester, 'List');
      await _longPress(tester, find.text('doc00000.bin'));
      await _tap(tester, find.text('Select all'));
      final selected = find.byWidgetPredicate(
        (w) => w is Text && RegExp(r'^\d+ files?$').hasMatch(w.data ?? ''),
        description: 'selected file count',
      );
      await _waitFor(tester, selected);
      final label = (selected.evaluate().first.widget as Text).data!;
      final downloads = Directory('${temp.path}/$runId/Downloads')
        ..createSync();
      FilePickerPlatform.instance = _FolderPicker(downloads.path);
      await measure('files: download $label (tap to ready)', () async {
        await _tap(tester, find.text('DOWNLOAD'));
        // The finished download is a tone success toast.
        await _waitFor(
          tester,
          find.text('$label saved to Downloads'),
          timeout: const Duration(minutes: 10),
        );
      });
      FilePickerPlatform.instance = _FolderPicker(dataset.path);
      // The app may already have left selection after the download.
      await tester.pump(const Duration(milliseconds: 300));
      if (find.text('Cancel').hitTestable().evaluate().isNotEmpty) {
        await _tap(tester, find.text('Cancel'));
      }
      await _setFilesLayout(tester, 'Mosaic'); // the default, for the next run

      // ── Back up after edits ───────────────────────────────────────────────
      _mutateDataset(dataset);
      await _openTab(tester, 'Backup');
      await _waitFor(tester, find.text('BACK UP NOW'));
      phases.reset();
      await measure('backup: 15 files changed (tap to done)', () async {
        await _tap(tester, find.text('BACK UP NOW'));
        await _waitForJob(tester, container, count: 3);
      });
      timings.addAll(phases.take('backup: 15 files changed'));

      // ── Folder sync: copy the folder to the same storage ─────────────────
      final repo = (await configs.getRepositories()).firstWhere(
        (r) => r.path.contains(runId),
      );
      // The row in "Your backups" (other text on the tab names the location
      // too, e.g. the latest version, which opens Files).
      await _openTab(tester, 'Backup');
      await _scrollTo(tester, locationRow);
      await _tap(tester, locationRow);
      await _waitFor(tester, find.byType(RepositoryDetailScreen));
      await _scrollTo(tester, find.text('New pair'));
      await _tap(tester, find.text('New pair'));
      await _enterField(tester, 'Documents mirror', 'Perf $runId');
      await _tap(tester, find.text('Choose'));
      await _waitFor(tester, find.textContaining('/$runId/Data'));
      await _enterField(
        tester,
        'mirrors/documents',
        cloudDrive
            ? '$runId-sync'
            : _target == 's3'
            ? '$_s3Bucket/$runId-sync'
            : (_sftpRoot.isEmpty ? '$runId-sync' : '$_sftpRoot/$runId-sync'),
      );
      await _tap(tester, find.text('On change + 15-minute check'));
      await _tap(tester, find.text('Manual only').last);
      await _scrollTo(tester, find.byKey(folderSyncSavePairKey));
      await _tap(tester, find.byKey(folderSyncSavePairKey));
      await _waitFor(tester, find.byTooltip('Run now'));
      final pair = (await pairs.forRepository(repo.id)).single;
      for (final step in [
        'folder sync: first copy (tap to done)',
        'folder sync: again, nothing changed (tap to done)',
      ]) {
        // The detail list is lazy; bring the pair row back into view first.
        await _scrollTo(tester, find.byTooltip('Run now'));
        final before = (await pairs.latestRun(pair.id))?.id;
        await measure(step, () async {
          await _tap(tester, find.byTooltip('Run now'));
          await _waitForSyncRun(tester, pairs, pair.id, after: before);
        });
      }

      // ── Clean up old versions (prune) ─────────────────────────────────────
      await _scrollTo(tester, find.byTooltip('Backup settings'), up: true);
      await _tap(tester, find.byTooltip('Backup settings'));
      await _scrollTo(tester, find.text('Clean up'));
      await _tap(tester, find.text('Clean up'));
      await _waitFor(tester, find.text('Clean Up Backup'));
      await measure('maintenance: clean up (tap to done)', () async {
        await _tap(tester, find.text('CLEAN UP').last);
        await _waitFor(
          tester,
          find.text('Cleanup completed successfully'),
          timeout: const Duration(minutes: 20),
        );
      });
    } finally {
      // Runs even when a step fails, so locations never pile up in the app
      // (each would slow the next run's dashboard).
      for (final repo in await configs.getRepositories()) {
        if (repo.path.contains('perf-app-')) {
          for (final pair in await pairs.forRepository(repo.id)) {
            await pairs.delete(pair.id);
          }
          await configs.removeRepository(repo.id);
          // As the app's "Remove this backup" does.
          await container.read(syncPolicyServiceProvider).deletePolicy(repo.id);
        }
      }
      // A connection the app's sign-in saved stays for the next run.
      if (dataset.parent.existsSync()) {
        await dataset.parent.delete(recursive: true);
      }
    }

    binding.reportData = {
      'target': _target,
      'files': _smallFiles + 2,
      'bytes': bytes,
      'perf': timings,
    };
    // debugPrint is throttled and drops its backlog when the app exits.
    // ignore: avoid_print
    print('[PerfResult] ${jsonEncode(binding.reportData)}');
  }, timeout: const Timeout(Duration(minutes: 90)));
}

/// Deterministic, incompressible tree like tool/perf/engine_bench.py's
/// "quick" profile: many small files plus two large ones.
Future<int> _makeDataset(Directory root) async {
  final random = Random(42);
  var total = 0;
  for (var i = 0; i < _smallFiles; i++) {
    final dir = Directory(
      '${root.path}/dir${(i % 30).toString().padLeft(3, '0')}/sub${i % 30 % 7}',
    );
    await dir.create(recursive: true);
    final size = 1024 + random.nextInt(15 * 1024);
    await File('${dir.path}/doc${i.toString().padLeft(5, '0')}.bin')
        .writeAsBytes(_randomBytes(random, size));
    total += size;
  }
  final media = Directory('${root.path}/media')..createSync(recursive: true);
  for (final name in ['photo0.jpg', 'video0.bin']) {
    // Large files go out in 8 MiB pieces: one buffer of the whole file
    // would need gigabytes for a big dataset.
    final file = await File('${media.path}/$name').open(mode: FileMode.write);
    var left = _largeMiB << 20;
    while (left > 0) {
      final piece = left < (8 << 20) ? left : (8 << 20);
      await file.writeFrom(_randomBytes(random, piece));
      left -= piece;
    }
    await file.close();
    total += _largeMiB << 20;
  }
  return total;
}

/// A typical day, as in tool/perf/engine_bench.py: edit 10 files, add 5.
void _mutateDataset(Directory root) {
  final random = Random(7);
  for (var i = 0; i < 10; i++) {
    final dir = (i * 3) % 30;
    final file = File(
      '${root.path}/dir${dir.toString().padLeft(3, '0')}/sub${dir % 7}/'
      'doc${(i * 3).toString().padLeft(5, '0')}.bin',
    );
    file.writeAsBytesSync(_randomBytes(random, file.lengthSync()));
  }
  for (var i = 0; i < 5; i++) {
    File('${root.path}/dir000/sub0/new$i.bin')
        .writeAsBytesSync(_randomBytes(random, 8192));
  }
}

/// Incompressible bytes, four per random draw.
Uint8List _randomBytes(Random random, int size) {
  final words = Uint32List((size + 3) ~/ 4);
  for (var i = 0; i < words.length; i++) {
    words[i] = random.nextInt(1 << 32);
  }
  return words.buffer.asUint8List(0, size);
}

class _FolderPicker extends FilePickerPlatform {
  _FolderPicker(this.path);
  final String path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => path;
}

/// Records how long a backup job spends in each phase the app shows.
class _PhaseRecorder {
  _PhaseRecorder(ProviderContainer container) {
    container.listen(backupQueueControllerProvider, (_, next) {
      final job = next.jobs.isEmpty ? null : next.jobs.last;
      if (job == null) return;
      final label = '${job.status.name}: ${job.progress.phase}';
      if (label == _label) return;
      _close();
      _label = label;
      _since = DateTime.now();
    });
  }

  final _phases = <String, int>{};
  String? _label;
  DateTime? _since;

  void _close() {
    if (_label == null || _since == null) return;
    _phases[_label!] =
        (_phases[_label!] ?? 0) +
        DateTime.now().difference(_since!).inMilliseconds;
  }

  void reset() {
    _phases.clear();
    _label = null;
    _since = null;
  }

  List<Map<String, Object?>> take(String prefix) {
    _close();
    _label = null;
    return [
      for (final entry in _phases.entries)
        if (!entry.key.startsWith('succeeded'))
          {'step': '$prefix › ${entry.key}', 'ms': entry.value},
    ];
  }
}

Future<void> _waitForJob(
  WidgetTester tester,
  ProviderContainer container, {
  required int count,
}) async {
  final deadline = DateTime.now().add(const Duration(minutes: 10));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
    final jobs = container.read(backupQueueControllerProvider).jobs;
    final done = jobs.where(
      (job) =>
          job.status == BackupQueueJobStatus.succeeded ||
          job.status == BackupQueueJobStatus.failed,
    );
    final failed = done.where(
      (job) => job.status == BackupQueueJobStatus.failed,
    );
    if (failed.isNotEmpty) fail('Backup failed: ${failed.last.errorMessage}');
    if (done.length >= count) return;
  }
  fail('Backup did not finish in time.');
}

/// Waits for a folder sync run newer than [after] to finish.
Future<void> _waitForSyncRun(
  WidgetTester tester,
  SyncPairService pairs,
  String pairId, {
  String? after,
}) async {
  final deadline = DateTime.now().add(const Duration(minutes: 60));
  var polled = DateTime.now();
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
    if (DateTime.now().difference(polled).inMilliseconds < 200) continue;
    polled = DateTime.now();
    final run = await pairs.latestRun(pairId);
    if (run == null || run.id == after || run.finishedAt == null) continue;
    if (run.status != SyncRunStatus.success) {
      fail('Folder sync ${run.status.name}: ${run.errorMessage}');
    }
    // The run row is written before the pair's own status; the user sees
    // the sync finish when the pair leaves "syncing" (Run now comes back).
    final pair = await pairs.get(pairId);
    if (pair == null) fail('Folder sync pair $pairId is gone.');
    if (pair.status == SyncPairStatus.syncing ||
        pair.status == SyncPairStatus.scanning) {
      if (DateTime.now().difference(run.finishedAt!) >
          const Duration(seconds: 60)) {
        fail('Folder sync run finished but the pair is still ${pair.status}.');
      }
      continue;
    }
    // ignore: avoid_print
    print('[Perf] folder sync stats ${run.statsJson}');
    return;
  }
  fail('Folder sync did not finish in time.');
}

/// Picks a layout in the Files tab's "View, sort and filter" sheet.
Future<void> _setFilesLayout(WidgetTester tester, String layout) async {
  await _tap(tester, find.byTooltip('View, sort and filter'));
  await _tap(tester, find.text(layout));
  await _scrollTo(tester, find.text('APPLY')); // the sheet's list is lazy
  await _tap(tester, find.text('APPLY'));
  await _waitFor(tester, find.text('APPLY'), gone: true);
}

/// Types into the text field with this hint or label.
Future<void> _enterField(
  WidgetTester tester,
  String hintOrLabel,
  String value,
) async {
  final field = find.byWidgetPredicate(
    (w) =>
        w is TextField &&
        (w.decoration?.hintText == hintOrLabel ||
            w.decoration?.labelText == hintOrLabel),
    description: 'field "$hintOrLabel"',
  );
  await _waitFor(tester, field);
  await enterTextReliably(tester, field, value);
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  bool up = false,
}) async {
  final all = find.byWidgetPredicate(
    (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    description: 'vertical scrollable',
  );
  await _waitFor(tester, all);
  // Hidden tabs stay mounted; scroll the list that is on screen.
  final onScreen = all.hitTestable();
  final lists = onScreen.evaluate().isNotEmpty ? onScreen : all;
  for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await tester.drag(lists.last, Offset(0, up ? 400 : -400));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _waitFor(tester, finder);
}

/// A floating tone toast covers the bottom tab bar until it expires.
Future<void> _waitForMessages(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline) &&
      find.byType(ToneToast).evaluate().isNotEmpty) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _openTab(WidgetTester tester, String label) async {
  Finder tab({bool? selected}) => find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        widget.properties.button == true &&
        widget.properties.label == label &&
        (selected == null || widget.properties.selected == selected),
    description: '$label tab',
  );
  await _waitForMessages(tester);
  // Hidden tabs stay mounted, so check the tab really switched.
  for (var attempt = 0; attempt < 5; attempt++) {
    await _tap(tester, tab());
    for (var i = 0; i < 20; i++) {
      if (tab(selected: true).evaluate().isNotEmpty) return;
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
  fail('The $label tab did not open.');
}

Future<void> _enter(WidgetTester tester, String field, String value) async {
  final finder = find.byKey(AppTestKeys.connectionField(field));
  await _waitFor(tester, finder);
  await enterTextReliably(tester, finder.last, value);
}

Future<void> _tap(WidgetTester tester, Finder finder) =>
    _gesture(tester, finder, tester.tap);

Future<void> _longPress(WidgetTester tester, Finder finder) =>
    _gesture(tester, finder, tester.longPress);

Future<void> _gesture(
  WidgetTester tester,
  Finder finder,
  Future<void> Function(Finder target) gesture,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (true) {
    await _waitFor(tester, finder);
    // Wait for sheets and pages to finish sliding in: a tap at a target that
    // is still moving lands elsewhere (or outside the window).
    final settle = DateTime.now().add(const Duration(seconds: 5));
    bool onTopNow() {
      try {
        return finder.hitTestable().evaluate().isNotEmpty;
      } on StateError {
        return false; // a .first/.last finder with no match
      }
    }

    while (!onTopNow() && DateTime.now().isBefore(settle)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    try {
      // Pushed pages keep the page below mounted offstage; use what is on top.
      final onTop = finder.hitTestable();
      final target = onTop.evaluate().isNotEmpty
          ? onTop.first
          : (finder.evaluate().length == 1 ? finder : finder.last);
      await tester.ensureVisible(target);
      await tester.pump(const Duration(milliseconds: 50));
      await gesture(target);
      await tester.pump(const Duration(milliseconds: 50));
      return;
    } on StateError {
      // Rebuilt away between finding and acting: find it again.
      if (DateTime.now().isAfter(deadline)) rethrow;
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

/// Pumps frames until [finder] matches (progress indicators never settle, so
/// pumpAndSettle cannot be used while the app works).
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
  bool gone = false,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (finder.evaluate().isNotEmpty != gone) return;
    final error = tester.takeException();
    if (error != null) fail('Flutter error while waiting for $finder: $error');
    await tester.pump(const Duration(milliseconds: 16));
  }
  // Only what is on screen: hidden tabs stay mounted in an IndexedStack.
  final visible = find
      .byType(Text)
      .hitTestable()
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .take(40)
      .join(' | ');
  final tooltips = find
      .byType(Tooltip)
      .hitTestable()
      .evaluate()
      .map((e) => (e.widget as Tooltip).message)
      .whereType<String>()
      .join(' | ');
  fail('Timed out waiting for $finder. Visible: $visible. Tooltips: $tooltips');
}
