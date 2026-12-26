import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_ignore_rules_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_sync_stopped_card.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/latest_run_providers.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../permissions/application/ask_for_file_access.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../../sync/presentation/sync_activity_section.dart';
import '../../sync/presentation/sync_tone_ui.dart';
import 'folder_sync_section.dart'
    show folderSyncEndpointLabel, folderSyncSetUpLine;
import '../application/folder_sync_conflicts.dart';
import '../application/folder_sync_runner.dart';
import '../application/folder_sync_scheduler.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_empty_side.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';
import 'folder_sync_conflict_rows.dart';
import 'folder_sync_pair_edit_screen.dart';
import 'folder_sync_progress.dart';
import 'folder_sync_review_sheet.dart';
import '../../activity/application/inline_jobs.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_button_pair.dart';

class FolderSyncPairDetailScreen extends ConsumerStatefulWidget {
  const FolderSyncPairDetailScreen({
    super.key,
    required this.pair,
    required this.repository,
  });

  final SyncPair pair;
  final RepositoryConfig repository;

  @override
  ConsumerState<FolderSyncPairDetailScreen> createState() =>
      _FolderSyncPairDetailScreenState();
}

class _FolderSyncPairDetailScreenState
    extends ConsumerState<FolderSyncPairDetailScreen> {
  late SyncPair _pair;
  SyncRun? _lastRun;

  /// The saved review of an empty-side stop the app did not poll itself
  /// (contract section 9).
  SyncEmptySideReview? _savedReview;
  bool _busy = false;
  bool _loading = false;
  Timer? _progressTimer;

  @override
  void initState() {
    super.initState();
    _pair = widget.pair;
    unawaited(_load());
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final service = ref.read(syncPairServiceProvider);
      final pair = await service.get(_pair.id);
      final run = await service.latestRun(_pair.id);
      final savedReview = await _loadSavedReview(run);
      if (!mounted) return;
      if (_lastRun?.status == SyncRunStatus.running &&
          run?.status != SyncRunStatus.running) {
        // The run that just ended may have found or closed conflicts.
        ref.invalidate(pairConflictsProvider(_pair.id));
      }
      setState(() {
        if (pair != null) _pair = pair;
        _lastRun = run;
        _savedReview = savedReview;
      });
      _syncProgressPolling();
    } on Object catch (error) {
      debugPrint('[FolderSyncPairDetail] load failed: $error');
    } finally {
      _loading = false;
    }
  }

  /// The review of an empty-side stop. A run this app polled carries it in
  /// `stats_json`; a stop the app did not run itself (daemon or scheduled
  /// run) is read back from the pair's state dir through the engine's
  /// `SyncLoadReview` (contract section 9), with the stored stats as the
  /// fallback when there is no file. A file from an older stop never replaces
  /// the review the newest run reported: when the two disagree, the run's own
  /// review wins.
  Future<SyncEmptySideReview?> _loadSavedReview(SyncRun? run) async {
    if (run == null || run.status != SyncRunStatus.failed) return null;
    if (folderSyncErrorCode(run.errorMessage) != 'SOURCE_EMPTY') return null;
    final inline = syncEmptySideReview(run.statsJson);
    final backgroundRun =
        run.triggerType == 'scheduled' ||
        run.triggerType == 'fileChange' ||
        run.triggerType == 'onFileChange';
    if (inline != null && !backgroundRun) return inline;
    SyncEmptySideReview? loaded;
    try {
      loaded = await ref.read(folderSyncRunnerProvider).loadReview(_pair.id);
    } on Object catch (error) {
      // No app storage, no engine, a bad state dir: the card falls back to
      // the run's own stats instead of losing the whole load.
      debugPrint('[FolderSyncPairDetail] load review failed: $error');
    }
    if (loaded != null &&
        (inline == null || loaded.id.isEmpty || loaded.id == inline.id)) {
      return loaded;
    }
    return inline;
  }

  void _syncProgressPolling() {
    final running =
        _pair.status == SyncPairStatus.syncing ||
        _pair.status == SyncPairStatus.scanning ||
        _lastRun?.status == SyncRunStatus.running;
    if (!running) {
      _progressTimer?.cancel();
      _progressTimer = null;
      return;
    }
    _progressTimer ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(_load());
    });
  }

  Future<void> _run({
    bool dryRun = false,
    String? confirmReviewId,
    String? resyncSide,
  }) async {
    // One run at a time: the buttons go disabled with _busy, but a double
    // tap can land before the first call sets it.
    if (_busy) return;
    setState(() => _busy = true);
    // The page may be closed before the sync has started.
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      var resync = false;
      var resyncMode = 'newer';
      if (_pair.mode == SyncMode.twoWay &&
          (_pair.lastRunId == null || _pair.needsResync)) {
        final choice = resyncSide ?? await _chooseResyncSide();
        if (choice == null) return;
        resync = true;
        resyncMode = choice;
      }

      await ref
          .read(folderSyncRunnerProvider)
          .start(
            _pair.id,
            dryRun: dryRun,
            resync: resync,
            resyncMode: resyncMode,
            confirmReviewId: confirmReviewId,
          );
      await _load();
    } on FolderSyncException catch (error) {
      _showError(error.message);
      await _load();
    } on Object catch (error) {
      _showError(
        uiErrorMessage(
          error,
          fallback: 'Folder sync could not be completed. Try again.',
        ),
      );
    } finally {
      container.invalidate(latestSyncPairRunProvider(_pair.id));
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Review" opens the REVIEW sheet (delete) or the
  /// copy confirm; confirming runs that sync once with the review's id, and a
  /// stop the engine repeats brings this page back with the new numbers.
  Future<void> _review() async {
    final stop = _emptySideStop();
    if (stop == null) return;
    final confirmed = await showFolderSyncReviewSheet(
      context,
      review: stop.review,
      pairName: _pair.name,
    );
    if (!confirmed || !mounted) return;
    // While the sheet was open a newer stop may have replaced
    // the review. Its id is not this sheet's id, so confirming would be a
    // mismatch; show the new card instead of running with the stale id.
    final latestReview = await _loadSavedReview(
      await ref.read(syncPairServiceProvider).latestRun(_pair.id),
    );
    if (!mounted) return;
    if (latestReview != null &&
        latestReview.id.isNotEmpty &&
        latestReview.id != stop.review.id) {
      await _load();
      return;
    }
    await _run(confirmReviewId: stop.review.id);
  }

  Future<String?> _chooseResyncSide() {
    return showToneSheet<String>(
      context,
      title: 'First two-way run',
      subtitle:
          'Choose which side wins files that changed on both sides during the '
          'initial resync. Later runs use the pair conflict policy.',
      builder: (sheetContext) => _ResyncChoiceSheet(
        pairName: _pair.name,
        modeLabel: _modeLabel(_pair.mode),
        lastRunLabel: _lastRun == null
            ? 'No runs yet'
            : '${_statusWord(_lastRun!.status)} · '
                  '${_RunsList._formatRunDate(_lastRun!.startedAt)}',
      ),
    );
  }

  Future<void> _cancel() async {
    setState(() => _busy = true);
    try {
      await ref.read(folderSyncRunnerProvider).cancel(_pair.id);
      await _load();
    } on FolderSyncException catch (error) {
      _showError(error.message);
    } on Object catch (error) {
      _showError(
        uiErrorMessage(
          error,
          fallback: 'Folder sync could not be completed. Try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _delete() {
    // → undo: the caller removes the row at once and shows the Undo toast;
    // only its expiry commits the delete.
    Navigator.of(context).pop(true);
  }

  void _editRules() => unawaited(_openEditor(focusNeverSync: true));

  /// "Turn on for this device": a pair from another device gets its folder
  /// here first, and a two-way pair the side that wins its first run.
  Future<void> _turnOn() async {
    if (_busy) return;
    Future<List<SyncEndpoint>?> choose(List<SyncEndpoint> endpoints) async {
      final result = <SyncEndpoint>[];
      for (final endpoint in endpoints) {
        if (endpoint.kind != 'local' || endpoint.setUpOn == null) {
          result.add(
            SyncEndpoint(
              kind: endpoint.kind,
              connectionId: endpoint.connectionId,
              remoteName: endpoint.remoteName,
              path: endpoint.path,
              localPath: endpoint.localPath,
            ),
          );
          continue;
        }
        final folder = await _pickFolder('Select the folder to sync');
        if (folder == null) return null;
        result.add(SyncEndpoint(path: folder, localPath: folder));
      }
      return result;
    }

    final sources = await choose(_pair.sources);
    if (sources == null || !mounted) return;
    final destinations = await choose(_pair.destinations);
    if (destinations == null || !mounted) return;
    final twoWay = _pair.mode == SyncMode.twoWay;
    final side = twoWay ? await _chooseResyncSide() : null;
    if (!mounted || (twoWay && side == null)) return;
    final saved = await _savePair(
      (pair) => pair.copyWith(
        enabled: true,
        sources: sources,
        destinations: destinations,
      ),
      shared: false,
    );
    if (saved && twoWay) await _run(resyncSide: side);
  }

  /// Changes the pair as it is stored now, so that an edit made elsewhere
  /// since this page opened stays. Without [shared] the change is this
  /// device's own and other devices do not get it.
  Future<bool> _savePair(
    SyncPair Function(SyncPair pair) change, {
    bool shared = true,
  }) async {
    try {
      final service = ref.read(syncPairServiceProvider);
      final current = await service.get(_pair.id);
      if (current == null) return false;
      final changed = change(current);
      final updated = changed.copyWith(
        needsResync: current.needsResync || changed.startsOver(current),
        updatedAt: shared ? DateTime.now() : null,
      );
      await service.save(updated);
      await ref.read(folderSyncSchedulerProvider).refresh();
      if (mounted) setState(() => _pair = updated);
      return mounted;
    } on Object catch (error) {
      debugPrint('[FolderSyncPairDetail] saving the pair failed: $error');
      _showError(
        uiErrorMessage(
          error,
          fallback: 'The sync pair could not be saved. Try again.',
        ),
      );
      return false;
    }
  }

  /// The newest run stopped by folder access, with
  /// the side that failed and the folder the card names.
  ({bool write, String folder})? _stoppedRun() {
    final run = _lastRun;
    if (run == null || run.status != SyncRunStatus.failed) return null;
    final code = folderSyncErrorCode(run.errorMessage);
    if (code == 'SOURCE_UNREADABLE') {
      return (write: false, folder: _baseName(_endpointPath(_pair.sources)));
    }
    if (code == 'DEST_PERMISSION_DENIED') {
      return (
        write: true,
        folder: _baseName(_endpointPath(_pair.destinations)),
      );
    }
    return null;
  }

  /// The newest run stopped because one side became empty: the review the card and its sheet work from, and the folder name
  /// both name.
  ({SyncEmptySideReview review, String folder})? _emptySideStop() {
    final run = _lastRun;
    if (run == null || run.status != SyncRunStatus.failed) return null;
    if (folderSyncErrorCode(run.errorMessage) != 'SOURCE_EMPTY') return null;
    final review = syncEmptySideReview(run.statsJson) ?? _savedReview;
    if (review == null || review.id.isEmpty) return null;
    final emptySide = review.side == 'destination'
        ? _pair.destinations
        : _pair.sources;
    final folder = review.name.isNotEmpty
        ? review.name
        : _baseName(_endpointPath(emptySide));
    if (folder.isEmpty) return null;
    return (review: review, folder: folder);
  }

  static String _endpointPath(List<SyncEndpoint> endpoints) {
    if (endpoints.isEmpty) return '';
    final endpoint = endpoints.first;
    return endpoint.localPath ?? endpoint.path;
  }

  /// The last path segment a card or a status line names: "Edits" for
  /// ~/Pictures/Edits, "Backup" for workfiles/Backup.
  static String _baseName(String path) {
    final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
    if (cleaned.isEmpty) return '';
    final parts = cleaned.split(RegExp(r'[/\\]'));
    return parts.last;
  }

  /// The skipped files of the newest run, from `sync_runs.stats_json`
  /// (contract section 5).
  ({List<BackupPathIssue> skipped, int count, int ignoreCount}) _runCounts(
    SyncRun? run,
  ) {
    var skipped = const <BackupPathIssue>[];
    var skippedCount = 0;
    var ignoreCount = 0;
    if (run != null) {
      try {
        final decoded = jsonDecode(run.statsJson);
        if (decoded is Map) {
          final rawSkipped = decoded['skipped'];
          if (rawSkipped is List) {
            skipped = rawSkipped
                .whereType<Map<Object?, Object?>>()
                .map(
                  (item) => BackupPathIssue.fromMap(
                    item.map((key, value) => MapEntry(key.toString(), value)),
                  ),
                )
                .toList(growable: false);
          }
          final rawCount = decoded['skipped_count'];
          skippedCount = rawCount is num ? rawCount.toInt() : skipped.length;
          final rawIgnore = decoded['ignore_problems_count'];
          ignoreCount = rawIgnore is num ? rawIgnore.toInt() : 0;
        }
      } on Object {
        // Malformed stats leave the card with no counts.
      }
    }
    return (skipped: skipped, count: skippedCount, ignoreCount: ignoreCount);
  }

  /// "Choose the folder again" re-grants access to the source
  /// the way the backup screens do (iOS document picker, FilePicker plus a
  /// macOS bookmark elsewhere) and saves the pair.
  Future<void> _chooseSourceFolder() async {
    final source = _pair.sources.isEmpty ? null : _pair.sources.first;
    if (source == null || source.kind != 'local') {
      await _openEditor();
      return;
    }
    final picked = await _pickFolder('Choose the folder again');
    if (picked == null) return;
    await _savePair(
      (pair) => pair.copyWith(
        sources: [
          source.copyWith(kind: 'local', path: picked, localPath: picked),
          ...pair.sources.skip(1),
        ],
      ),
    );
  }

  /// A folder of this device, with lasting access to it; null when the
  /// person closed the picker.
  Future<String?> _pickFolder(String dialogTitle) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final picked = await ref
          .read(folderPermissionsControllerProvider.notifier)
          .pickFolder();
      return mounted ? picked?.path : null;
    }
    if (!await askForFileAccess(ref)) {
      _showError(fileAccessStillOffCopy().message);
      return null;
    }
    final dir = await FilePicker.getDirectoryPath(dialogTitle: dialogTitle);
    if (dir == null || dir.trim().isEmpty || !mounted) return null;
    unawaited(
      ref.read(folderPermissionsControllerProvider.notifier).remember(dir),
    );
    return dir;
  }

  /// "Choose another folder" picks a new destination. A local
  /// destination is picked with the folder picker; a backend destination is
  /// a prefix, so the pair editor's Destination section is where it is
  /// chosen and saved.
  Future<void> _chooseDestinationFolder() async {
    final destination = _pair.destinations.isEmpty
        ? null
        : _pair.destinations.first;
    if (destination == null || destination.kind != 'local') {
      await _openEditor();
      return;
    }
    final picked = await _pickFolder('Choose another folder');
    if (picked == null) return;
    await _savePair(
      (pair) => pair.copyWith(
        destinations: [
          destination.copyWith(kind: 'local', path: picked, localPath: picked),
          ...pair.destinations.skip(1),
        ],
      ),
    );
  }

  Future<void> _openEditor({bool focusNeverSync = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FolderSyncPairEditScreen(
          repository: widget.repository,
          pair: _pair,
          focusNeverSync: focusNeverSync,
        ),
      ),
    );
    if (mounted) await _load();
  }

  /// "Always skip these files" appends the listed paths to the
  /// pair's Never sync list as path entries, deduped, and saves at once.
  Future<void> _alwaysSkip() async {
    final paths = _runCounts(_lastRun).skipped
        .map((item) => item.path)
        .where((path) => path.trim().isNotEmpty)
        .toList(growable: false);
    if (paths.isEmpty) return;
    try {
      final service = ref.read(syncPairServiceProvider);
      final current = await service.get(_pair.id);
      if (current == null) return;
      final rules = current.excludeRules.addSkippedPaths(paths);
      if (rules.rules == current.excludeRules) return;
      final updated = current.copyWith(
        excludeRules: rules.rules,
        updatedAt: DateTime.now(),
      );
      await service.save(updated);
      if (!mounted) return;
      setState(() => _pair = updated);
    } on Object catch (error) {
      debugPrint('[FolderSyncPairDetail] always-skip failed: $error');
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Your changes were not saved. Try again.',
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    }
  }

  /// The newest run's failure in user-facing copy, never the raw engine text
  /// The stopped card carries the access copy itself, so
  /// this is only for the other codes.
  String? _mappedRunError({required bool stopped}) {
    final run = _lastRun;
    final message = run?.errorMessage?.trim() ?? '';
    if (stopped || run == null || message.isEmpty) return null;
    if (run.status != SyncRunStatus.failed) return null;
    final code = looksLikeLocalNetworkDenied(message)
        ? 'LOCAL_NETWORK_DENIED'
        : folderSyncErrorCode(message);
    if (code != null) {
      final copy = uiErrorCopyForCode(
        code,
        context: UiErrorContext.folderSync,
        subject: _baseName(_endpointPath(_pair.sources)),
        details: message,
      );
      if (copy != null) return copy.message;
    }
    final index = message.indexOf(':');
    return index < 0 ? message : message.substring(index + 1).trim();
  }

  void _showError(String message) {
    if (!mounted) return;
    showToneToast(context, message: message, type: ToneToastType.error);
  }

  @override
  Widget build(BuildContext context) {
    final running =
        _pair.status == SyncPairStatus.syncing ||
        _pair.status == SyncPairStatus.scanning;
    final source = _pair.sources.isEmpty
        ? '—'
        : folderSyncEndpointLabel(_pair.sources.first);
    final destination = _pair.destinations.isEmpty
        ? '—'
        : (_pair.destinations.first.setUpPath ?? _pair.destinations.first.path);
    final setUpOn = _pair.setUpOn;
    final latestPairRun = ref
        .watch(latestSyncPairRunProvider(_pair.id))
        .asData
        ?.value;
    final ignoreProblems = latestPairRun?.ignoreProblems ?? const [];
    final stopped = _stoppedRun();
    // The amber card of an empty-side stop takes the
    // rose card's place; both stop the page the same way.
    final emptySide = stopped == null ? _emptySideStop() : null;
    final anyStopped = stopped != null || emptySide != null;
    // A run in its three tries reports its waiting block in
    // every poll, so the Last run card and the rows read the waiting line.
    final waiting = _lastRun?.status == SyncRunStatus.running
        ? syncEmptySideWaiting(_lastRun!.statsJson)
        : null;
    final runCounts = _runCounts(_lastRun);
    final skipped = runCounts.skipped;
    final hasSkipped = runCounts.count > 0;
    // The pushed header reads the stopped state, not "Error".
    final statusWord = setUpOn != null
        ? 'Off on this device'
        : anyStopped
        ? 'Sync stopped'
        : _statusLabel(_pair.status);
    final stoppedCopy = stopped == null
        ? null
        : syncStoppedCardCopy(write: stopped.write, folder: stopped.folder);
    final emptySideCopy = emptySide == null
        ? null
        : syncEmptySideCardCopy(
            copy: !emptySide.review.deletes,
            folder: emptySide.folder,
            reason: emptySide.review.reason,
          );

    return InlineJobRegistration(
      jobIds: running ? ['folder-sync-${_pair.id}'] : const <String>[],
      child: QuietPage(
        maxWidth: 1200,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TonePushedHeader(
              title: _pair.name,
              subtitle: '${_modeLabel(_pair.mode)} · $statusWord',
              onBack: () => Navigator.of(context).maybePop(),
              wideEdgeOutset: 80,
              wideSubtitleGap: 4,
            ),
            Builder(
              builder: (context) {
                final wide = MediaQuery.sizeOf(context).width >= 860;
                return SizedBox(height: wide ? 28 : 20);
              },
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 860;
                // Design a stopped pair shows the amber or the
                // rose card, the facts, the rules line and Last run; the phone
                // keeps nothing else, the desktop keeps its actions.
                final stoppedWide = anyStopped && wide;
                final showActions = !anyStopped || stoppedWide;
                final details = <Widget>[
                  if (stoppedCopy != null) ...[
                    ToneSyncStoppedCard(
                      title: stoppedCopy.title!,
                      primaryLabel: stoppedCopy.actionLabel!,
                      onPrimary: stopped!.write
                          ? _chooseDestinationFolder
                          : _chooseSourceFolder,
                      onTryAgain: _busy ? null : () => _run(),
                    ),
                    // A 16 px gap under the rose card.
                    const SizedBox(height: 16),
                  ] else if (emptySideCopy != null) ...[
                    // The same card in amber with the amber
                    // "skipped" art, Review first, Try again second.
                    ToneSyncStoppedCard(
                      title: emptySideCopy.title!,
                      body: emptySideCopy.message,
                      primaryLabel: 'Review',
                      primaryIcon: 'list',
                      role: ToneRole.amber,
                      illustration: ToneIllustrationSubject.skipped,
                      onPrimary: _busy ? null : _review,
                      onTryAgain: _busy ? null : () => _run(),
                    ),
                    const SizedBox(height: 16),
                  ] else if (setUpOn != null) ...[
                    ToneBanner(
                      role: ToneRole.violet,
                      icon: 'laptop',
                      title: folderSyncSetUpLine(setUpOn),
                      body: folderSyncModeNote(
                        _pair.mode,
                        localSource: _pair.sources.any(
                          (side) => side.kind == 'local',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ToneButton(
                      label: 'Turn on for this device',
                      icon: 'folder',
                      expand: true,
                      onPressed: _busy ? null : _turnOn,
                    ),
                    const SizedBox(height: 16),
                  ],
                  ToneGroupCard(
                    children: [
                      SyncFactRow(label: 'Source', value: source),
                      SyncFactRow(label: 'Destination', value: destination),
                      SyncFactRow(
                        label: 'Include source folder',
                        value: _pair.includeSourceFolder ? 'Yes' : 'No',
                      ),
                      SyncFactRow(
                        label: 'Max deletes',
                        value: _pair.maxDeleteCount == 0
                            ? 'Unlimited'
                            : _pair.maxDeleteCount.toString(),
                      ),
                      SyncFactRow(
                        label: 'Trash',
                        value: _pair.trashEnabled
                            ? '${_pair.trashRetentionDays}-day retention'
                            : 'Off',
                      ),
                      SyncFactRow(
                        label: 'Encryption',
                        value: _pair.encryptionMode,
                      ),
                    ],
                  ),
                  // Design the rules line sits in the 24 px gap under the
                  // facts, the amber problem line pushes the next block to 46.
                  const SizedBox(height: 4),
                  ToneExcludeRulesLine(rules: _pair.excludeRules, sync: true),
                  if (ignoreProblems.isNotEmpty || hasSkipped) ...[
                    const SizedBox(height: 5),
                    ToneIgnoreProblemsLine(
                      problems: ignoreProblems,
                      count: latestPairRun?.ignoreProblemsCount,
                      skipped: skipped,
                      skippedCount: hasSkipped ? runCounts.count : null,
                      sync: true,
                      finishedAt: latestPairRun?.finishedAt,
                      onEditRules: _editRules,
                      skippedSubject: _pair.name,
                      onSkippedTryAgain: _busy ? null : () => _run(),
                      onSkippedAlwaysSkip: _alwaysSkip,
                    ),
                  ],
                  if (_lastRun != null) ...[
                    const SizedBox(height: 3),
                    _RunSummary(
                      run: _lastRun!,
                      fraction: folderSyncRunFraction(_lastRun),
                      warnings:
                          ignoreProblems.isNotEmpty ||
                          (hasSkipped && !anyStopped),
                      stopped: anyStopped,
                      emptySide: emptySide != null,
                      waiting: waiting,
                      errorCopy: _mappedRunError(stopped: anyStopped),
                    ),
                  ],
                  if (!wide && !anyStopped) ...[
                    const SizedBox(height: 20),
                    _ConflictsList(
                      pairId: _pair.id,
                      emptyBottomGap: 2,
                      cardBottomGap: 20,
                    ),
                  ],
                  if (showActions) ...[
                    SizedBox(height: wide ? 24 : 0),
                    if (setUpOn == null) ...[
                      _buildActions(running, wide: wide),
                      SizedBox(height: wide ? 16 : 8),
                    ],
                    _buildEditDelete(canEdit: setUpOn == null),
                  ],
                  // The design's phone page ends after the actions while the
                  // run waits ("Waiting"); the desktop keeps its runs
                  // list.
                  if (!anyStopped && (waiting == null || wide)) ...[
                    SizedBox(height: wide ? 24 : 20),
                    const ToneSectionLabel('Recent runs'),
                    _RunsList(pairId: _pair.id),
                  ],
                ];

                if (!wide) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: details,
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 520,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: details,
                      ),
                    ),
                    const SizedBox(width: 40),
                    Expanded(
                      child: DesktopSidebarColumn(
                        children: [
                          _ConflictsList(pairId: _pair.id),
                          SidebarFolderSyncSection(
                            repository: widget.repository,
                          ),
                          const SyncActivitySection(limit: 4),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _buildActions(bool running, {required bool wide}) {
    return ToneButtonPair(
      spacing: wide ? 20 : 12,
      first: running
          ? ToneButton(
              label: 'Cancel',
              icon: 'square',
              expand: true,
              onPressed: _busy ? null : _cancel,
            )
          : ToneButton(
              label: 'Run now',
              icon: 'play',
              expand: true,
              onPressed: _busy ? null : () => _run(),
            ),
      second: ToneButton(
        label: 'Dry run',
        kind: ToneButtonKind.secondary,
        expand: true,
        onPressed: _busy || running ? null : () => _run(dryRun: true),
      ),
    );
  }

  Widget _buildEditDelete({required bool canEdit}) {
    return ToneGroupCard(
      children: [
        if (canEdit)
          ToneListRow(
            title: 'Edit pair',
            leading: ToneIcon(
              'pencil',
              size: 20,
              role: ToneRole.device,
              color: context.mono.ink,
            ),
            showChevron: true,
            height: 56,
            onTap: _busy ? null : _openEditor,
          ),
        ToneListRow(
          title: 'Delete pair',
          leading: ToneIcon(
            'trash',
            size: 20,
            role: ToneRole.rose,
            color: ToneRole.rose.accent(Theme.of(context).brightness),
          ),
          danger: true,
          showChevron: false,
          height: 56,
          onTap: _busy ? null : _delete,
        ),
      ],
    );
  }

  static String _modeLabel(SyncMode mode) => switch (mode) {
    SyncMode.copy => 'Copy',
    SyncMode.mirror => 'Mirror',
    SyncMode.move => 'Move',
    SyncMode.twoWay => 'Two-way',
  };

  static String _statusLabel(SyncPairStatus status) => switch (status) {
    SyncPairStatus.idle => 'Up to date',
    SyncPairStatus.scanning => 'Scanning',
    SyncPairStatus.syncing => 'Syncing',
    SyncPairStatus.verifying => 'Verifying',
    SyncPairStatus.paused => 'Paused',
    SyncPairStatus.offline => 'Offline',
    SyncPairStatus.conflict => 'Conflict',
    SyncPairStatus.needsResync => 'Needs resync',
    SyncPairStatus.error => 'Error',
    SyncPairStatus.disabled => 'Disabled',
  };
}

class _ResyncChoiceSheet extends StatefulWidget {
  const _ResyncChoiceSheet({
    required this.pairName,
    required this.modeLabel,
    required this.lastRunLabel,
  });

  final String pairName;
  final String modeLabel;
  final String lastRunLabel;

  @override
  State<_ResyncChoiceSheet> createState() => _ResyncChoiceSheetState();
}

class _ResyncChoiceSheetState extends State<_ResyncChoiceSheet> {
  String _choice = 'newer';

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            _SheetSummaryRow(label: 'Pair', value: widget.pairName),
            _SheetSummaryRow(label: 'Mode', value: widget.modeLabel),
            _SheetSummaryRow(label: 'Last run', value: widget.lastRunLabel),
          ],
        ),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            _ResyncOptionRow(
              label: 'Newer wins',
              selected: _choice == 'newer',
              onTap: () => setState(() => _choice = 'newer'),
            ),
            _ResyncOptionRow(
              label: 'Local wins',
              selected: _choice == 'path1',
              onTap: () => setState(() => _choice = 'path1'),
            ),
            _ResyncOptionRow(
              label: 'Remote wins',
              selected: _choice == 'path2',
              onTap: () => setState(() => _choice = 'path2'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        ToneButton(
          label: 'Run now',
          expand: true,
          onPressed: () => Navigator.of(context).pop(_choice),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _SheetSummaryRow extends StatelessWidget {
  const _SheetSummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(
              label,
              style: context.toneRowTitle.copyWith(fontWeight: FontWeight.w500),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.toneBody.copyWith(fontSize: 13, height: 18 / 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResyncOptionRow extends StatelessWidget {
  const _ResyncOptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return quietTappable(
      onTap: onTap,
      selected: selected,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 14.5,
                  height: 20 / 14.5,
                  color: mono.ink,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 12),
              QuietGlyph('check', size: 17, color: mono.ink),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConflictsList extends ConsumerWidget {
  const _ConflictsList({
    required this.pairId,
    this.emptyBottomGap = 0,
    this.cardBottomGap = 0,
  });

  final String pairId;
  final double emptyBottomGap;
  final double cardBottomGap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conflicts =
        (ref.watch(pairConflictsProvider(pairId)).asData?.value ??
                const <SyncConflict>[])
            .where((conflict) => conflict.resolution == 'unresolved')
            .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Conflicts'),
        if (conflicts.isEmpty) ...[
          Text(
            'No unresolved conflicts.',
            style: context.toneBody.copyWith(fontSize: 13),
          ),
          SizedBox(height: emptyBottomGap),
        ] else
          Padding(
            padding: EdgeInsets.only(bottom: cardBottomGap),
            child: FolderSyncConflictRows(pairId: pairId, conflicts: conflicts),
          ),
      ],
    );
  }
}

class _RunSummary extends StatelessWidget {
  const _RunSummary({
    required this.run,
    this.fraction,
    this.warnings = false,
    this.stopped = false,
    this.emptySide = false,
    this.waiting,
    this.errorCopy,
  });

  final SyncRun run;
  final double? fraction;

  /// The newest run hit ignore-file problems or skipped files: amber
  /// "Completed with warnings".
  final bool warnings;

  /// The newest run stopped: "Sync stopped" with the time and no raw engine
  /// text, rose for folder access, amber for an
  /// empty side.
  final bool stopped;
  final bool emptySide;

  /// A run waiting through its three tries reads the amber
  /// waiting line with "3 tries · 1 minute apart" under it, and draws no
  /// progress bar while it waits.
  final SyncEmptySideWaiting? waiting;

  /// Mapped failure copy for the other codes; never the raw engine text.
  final String? errorCopy;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    Map<String, dynamic> data = const {};
    try {
      final decoded = jsonDecode(run.statsJson);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Keep the summary minimal when stats are malformed.
    }
    final files = data['filesDone'] ?? 0;
    final bytes = data['bytesDone'] ?? 0;
    final running = run.status == SyncRunStatus.running;
    final waitingLine = waiting != null;
    final radius = BorderRadius.circular(ToneRadius.card);
    return Container(
      key: const ValueKey('pair-last-run-card'),
      padding: EdgeInsets.fromLTRB(16, 15, 16, running ? 10 : 11),
      decoration: BoxDecoration(color: mono.surface, borderRadius: radius),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: mono.line),
        borderRadius: radius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            waitingLine
                ? 'Last run · ${waiting!.statusLine}'
                : stopped
                ? 'Last run · Sync stopped'
                : 'Last run · ${warnings ? 'Completed with warnings' : _runTitle(run)}',
            style: context.toneRowTitle.copyWith(
              color: waitingLine || (stopped && emptySide)
                  ? ToneRole.amber.accent(brightness)
                  : stopped
                  ? ToneRole.rose.accent(brightness)
                  : warnings
                  ? ToneRole.amber.accent(brightness)
                  : null,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            waitingLine
                ? SyncEmptySideWaiting.detailLine
                : stopped
                ? formatFriendlyDateTime(run.finishedAt ?? run.startedAt)
                : '$files files · ${TransferFormatters.formatBytes(bytes is num ? bytes : 0)}',
            style: context.toneBody.copyWith(fontSize: 13, height: 16 / 13),
          ),
          if (!stopped && errorCopy != null) ...[
            const SizedBox(height: 8),
            Text(
              errorCopy!,
              style: context.toneBody.copyWith(
                fontSize: 12.5,
                color: mono.danger,
              ),
            ),
          ],
          if (running && !waitingLine) ...[
            const SizedBox(height: 11),
            ToneProgressBar(
              value: fraction ?? 0,
              indeterminate: fraction == null,
              role: ToneRole.violet,
              backgroundColor: mono.surface,
              semanticLabel: 'Sync job progress',
            ),
          ],
        ],
      ),
    );
  }

  static String _runTitle(SyncRun run) {
    if (run.dryRun && run.status == SyncRunStatus.success) {
      return 'Dry run succeeded';
    }
    return _statusWord(run.status);
  }
}

class _RunsList extends ConsumerWidget {
  const _RunsList({required this.pairId});

  final String pairId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<List<SyncRun>>(
      future: ref.watch(syncPairServiceProvider).runs(pairId, limit: 10),
      builder: (context, snapshot) {
        final runs = snapshot.data ?? const <SyncRun>[];
        if (runs.isEmpty) {
          return Text(
            'No runs yet.',
            style: context.toneBody.copyWith(fontSize: 13),
          );
        }
        return ToneGroupCard(
          children: [
            for (var i = 0; i < runs.length; i++)
              ToneListRow(
                title: runs[i].dryRun
                    ? 'Dry run · ${_statusWord(runs[i].status)}'
                    : i == 0 && _hasRunWarnings(runs[i].statsJson)
                    ? 'Completed with warnings'
                    : _statusWord(runs[i].status),
                subtitle: _formatRunDate(runs[i].startedAt),
                trailing: Text(
                  _modeLabel(runs[i].mode),
                  style: context.toneBody.copyWith(fontSize: 13),
                ),
                height: 56,
              ),
          ],
        );
      },
    );
  }

  static String _modeLabel(SyncMode mode) => switch (mode) {
    SyncMode.copy => 'Copy',
    SyncMode.mirror => 'Mirror',
    SyncMode.move => 'Move',
    SyncMode.twoWay => 'Two-way',
  };

  static String _formatRunDate(DateTime value) => formatFriendlyDateTime(value);
}

/// True when a run's stats carry ignore-file problems or skipped files
bool _hasRunWarnings(String statsJson) {
  if (statsJson.trim().isEmpty) return false;
  try {
    final decoded = jsonDecode(statsJson);
    if (decoded is! Map) return false;
    if (IgnoreProblem.listFromJson(decoded['ignore_problems']).isNotEmpty) {
      return true;
    }
    final count = decoded['skipped_count'];
    if (count is num && count > 0) return true;
    final skipped = decoded['skipped'];
    return skipped is List && skipped.isNotEmpty;
  } on Object {
    return false;
  }
}

String _statusWord(SyncRunStatus status) => switch (status) {
  SyncRunStatus.queued => 'Queued',
  SyncRunStatus.running => 'Running',
  SyncRunStatus.success => 'Succeeded',
  SyncRunStatus.failed => 'Failed',
  SyncRunStatus.cancelled => 'Cancelled',
  SyncRunStatus.interrupted => 'Interrupted',
};
