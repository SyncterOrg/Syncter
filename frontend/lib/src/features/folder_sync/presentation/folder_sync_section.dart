import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../activity/application/inline_jobs.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../../folder_sync/application/folder_sync_scheduler.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_empty_side.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';
import 'folder_sync_pair_detail_screen.dart';
import 'folder_sync_pair_edit_screen.dart';
import 'folder_sync_progress.dart';

class FolderSyncSection extends ConsumerStatefulWidget {
  const FolderSyncSection({
    super.key,
    required this.repository,
    this.showAction = true,
    this.isWeb = kIsWeb,
  });

  final RepositoryConfig repository;

  /// Draw the section's own "New pair" link; the desktop Folder sync screen
  /// puts it in the header instead.
  final bool showAction;

  /// Web builds show the in-page native-app-only notice. Tests override this
  /// to cover the web state on the VM.
  final bool isWeb;

  @override
  ConsumerState<FolderSyncSection> createState() => _FolderSyncSectionState();
}

class _FolderSyncSectionState extends ConsumerState<FolderSyncSection> {
  StreamSubscription<List<SyncPair>>? _subscription;
  List<SyncPair> _pairs = const [];
  final Set<String> _pendingDeleteIds = <String>{};
  final Map<String, double?> _fractions = <String, double?>{};

  /// The status line of every pair that has one beyond its plain mode/status:
  /// a rose folder-access stop, an amber empty-side stop
  /// Or the amber waiting line of a run in its three tries
  final Map<String, ({String text, ToneRole role})> _statusLines =
      <String, ({String text, ToneRole role})>{};
  Timer? _progressTimer;
  bool _refreshingFractions = false;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isWeb) {
      _loading = false;
    } else {
      _subscribe();
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    final subscription = _subscription;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
  }

  static bool _isRunningPair(SyncPair pair) =>
      pair.status == SyncPairStatus.syncing ||
      pair.status == SyncPairStatus.scanning;

  void _syncProgressPolling(List<SyncPair> pairs) {
    final hasRunning = pairs.any(_isRunningPair);
    if (!hasRunning) {
      _progressTimer?.cancel();
      _progressTimer = null;
      return;
    }
    _progressTimer ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
      unawaited(_refreshFractions());
    });
  }

  Future<void> _refreshFractions() async {
    if (_refreshingFractions) return;
    _refreshingFractions = true;
    try {
      final running = _pairs.where(_isRunningPair).toList(growable: false);
      if (running.isEmpty) {
        if (_fractions.isNotEmpty && mounted) {
          setState(_fractions.clear);
        }
        return;
      }
      final service = ref.read(syncPairServiceProvider);
      final next = <String, double?>{};
      for (final pair in running) {
        try {
          next[pair.id] = folderSyncRunFraction(
            await service.latestRun(pair.id),
          );
        } on Object catch (error) {
          debugPrint('[FolderSyncSection] run progress failed: $error');
          next[pair.id] = null;
        }
      }
      if (!mounted || mapEquals(_fractions, next)) return;
      setState(() {
        _fractions
          ..clear()
          ..addAll(next);
      });
    } finally {
      _refreshingFractions = false;
    }
  }

  /// The row of a stopped or waiting pair reads
  /// its own line instead of the plain mode/status, in the design's colour.
  Future<void> _refreshStoppedLines(List<SyncPair> pairs) async {
    final service = ref.read(syncPairServiceProvider);
    final lines = <String, ({String text, ToneRole role})>{};
    for (final pair in pairs) {
      try {
        final run = await service.latestRun(pair.id);
        if (run == null) continue;
        if (run.status == SyncRunStatus.failed &&
            pair.status == SyncPairStatus.error) {
          final line = _stoppedLine(pair, run);
          if (line != null) lines[pair.id] = line;
          continue;
        }
        if (run.status == SyncRunStatus.running) {
          final waiting = syncEmptySideWaiting(run.statsJson);
          if (waiting != null) {
            lines[pair.id] = (text: waiting.statusLine, role: ToneRole.amber);
          }
        }
      } on Object catch (error) {
        debugPrint('[FolderSyncSection] stopped status failed: $error');
      }
    }
    if (!mounted) return;
    setState(
      () => _statusLines
        ..clear()
        ..addAll(lines),
    );
  }

  /// One stopped pair's line: rose for folder access, amber for an empty
  /// side; null for a stop this code does not draw a line for.
  ({String text, ToneRole role})? _stoppedLine(SyncPair pair, SyncRun run) {
    final code = folderSyncErrorCode(run.errorMessage);
    final write = code == 'DEST_PERMISSION_DENIED';
    if (write || code == 'SOURCE_UNREADABLE') {
      final path = write
          ? (pair.destinations.isEmpty ? '' : pair.destinations.first.path)
          : (pair.sources.isEmpty
                ? ''
                : (pair.sources.first.localPath ?? pair.sources.first.path));
      final folder = _baseName(path);
      if (folder.isEmpty) return null;
      return (
        text: syncStoppedStatusLine(write: write, folder: folder),
        role: ToneRole.rose,
      );
    }
    if (code == 'BACKUP_STORAGE') {
      return (
        text: 'Sync stopped · $syncBackupStorageCause',
        role: ToneRole.rose,
      );
    }
    if (code != 'SOURCE_EMPTY') return null;
    final review = syncEmptySideReview(run.statsJson);
    if (review == null) return null;
    final emptySide = review.side == 'destination'
        ? pair.destinations
        : pair.sources;
    final folder = review.name.isNotEmpty
        ? review.name
        : _baseName(
            emptySide.isEmpty
                ? ''
                : (emptySide.first.localPath ?? emptySide.first.path),
          );
    if (folder.isEmpty) return null;
    return (
      text: syncEmptySideStatusLine(folder: folder, reason: review.reason),
      role: ToneRole.amber,
    );
  }

  static String _baseName(String path) {
    final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
    if (cleaned.isEmpty) return '';
    return cleaned.split(RegExp(r'[/\\]')).last;
  }

  void _subscribe() {
    final previous = _subscription;
    if (previous != null) unawaited(previous.cancel());
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _subscription = ref
          .read(syncPairServiceProvider)
          .watchForRepository(widget.repository.id)
          .listen(
            (pairs) {
              if (!mounted) return;
              setState(() {
                _pairs = pairs;
                _loading = false;
                _error = null;
              });
              _syncProgressPolling(pairs);
              if (pairs.any(_isRunningPair)) {
                unawaited(_refreshFractions());
              }
              unawaited(_refreshStoppedLines(pairs));
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!mounted) return;
              _progressTimer?.cancel();
              _progressTimer = null;
              setState(() {
                _error = error;
                _loading = false;
              });
            },
          );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isWeb) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneSectionLabel('Folder sync'),
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: ToneEmptyState(
              subject: ToneIllustrationSubject.sync,
              title: 'Available in the native app',
              body:
                  'Folder sync needs a direct FFI backend connection. The browser '
                  'build can browse and restore, but cannot run a sync pair yet.',
            ),
          ),
        ],
      );
    }
    final pairs = _pairs
        .where((pair) => !_pendingDeleteIds.contains(pair.id))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showAction) ...[
          ToneSectionHeader(
            'Folder sync',
            actionLabel: 'New pair',
            onAction: () => _openEditor(context, ref),
          ),
          SizedBox(height: pairs.isEmpty ? 10 : 2),
        ] else
          const ToneSectionLabel('Folder sync'),
        if (_loading)
          const ToneSkeleton(rows: 2, rowHeight: 84)
        else if (_error != null)
          ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: 'Could not load folder sync pairs',
            body: uiErrorMessage(
              _error!,
              fallback:
                  'Folder sync pairs could not be loaded. Check the '
                  'connection and try again.',
            ),
            actionLabel: 'Retry',
            onAction: _subscribe,
          )
        else if (pairs.isEmpty)
          const ToneEmptyState(
            subject: ToneIllustrationSubject.sync,
            title: 'No folder sync pairs',
            body:
                'Mirror a working folder to this backup\'s storage '
                'without sending file data through Syncter cloud.',
          )
        else
          ToneGroupCard(
            children: [
              for (final pair in pairs)
                // A pair card grows into its detail page (container transform).
                OpenContainer<bool>(
                  transitionDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : AppMotion.page,
                  closedElevation: 0,
                  openElevation: 0,
                  closedColor: context.mono.surface,
                  openColor: context.quietCanvas,
                  closedShape: const RoundedRectangleBorder(),
                  onClosed: (deleted) => _afterDetailClosed(ref, pair, deleted),
                  closedBuilder: (context, open) => _PairRow(
                    pair: pair,
                    fraction: _fractions[pair.id],
                    statusLine: _statusLines[pair.id]?.text,
                    statusRole: _statusLines[pair.id]?.role,
                    onTap: open,
                    onRun: () => _run(context, ref, pair),
                    onCancel: () => _cancel(context, ref, pair),
                  ),
                  openBuilder: (context, _) => FolderSyncPairDetailScreen(
                    pair: pair,
                    repository: widget.repository,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _openEditor(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FolderSyncPairEditScreen(repository: widget.repository),
      ),
    );
  }

  /// The detail page pops `true` when it deleted the pair.
  void _afterDetailClosed(WidgetRef ref, SyncPair pair, bool? deleted) {
    if (!mounted || deleted != true) return;
    // The pair disappears at once; only the toast expiry commits the
    // delete, and Undo puts the row back without touching storage. Read the
    // services now: the toast lives on the root overlay, so its commit can
    // run after this section is disposed.
    final pairs = ref.read(syncPairServiceProvider);
    final scheduler = ref.read(folderSyncSchedulerProvider);
    final metadata = ref.read(folderSyncMetadataSyncServiceProvider);
    setState(() => _pendingDeleteIds.add(pair.id));
    unawaited(
      showUndoToast(
        context,
        message: 'Pair deleted',
        sub: 'Files already on the backend are not deleted.',
        icon: 'trash',
        duration: const Duration(seconds: 5),
        onCommit: () => _commitDelete(pair, pairs, scheduler, metadata),
        onUndo: () {
          if (!mounted) return;
          setState(() => _pendingDeleteIds.remove(pair.id));
        },
      ),
    );
  }

  Future<void> _commitDelete(
    SyncPair pair,
    SyncPairService pairs,
    FolderSyncScheduler scheduler,
    FolderSyncMetadataSyncService metadata,
  ) async {
    try {
      await pairs.delete(pair.id);
      await scheduler.refresh();
      unawaited(
        metadata.sync().catchError((Object error) {
          debugPrint('[FolderSyncSection] metadata sync failed: $error');
          return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
        }),
      );
      if (mounted) {
        setState(() {
          _pairs = _pairs
              .where((candidate) => candidate.id != pair.id)
              .toList(growable: false);
          _pendingDeleteIds.remove(pair.id);
        });
      }
    } on Object catch (error) {
      debugPrint('[FolderSyncSection] delete failed: $error');
      if (!mounted) return;
      setState(() => _pendingDeleteIds.remove(pair.id));
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'The sync pair could not be deleted. Try again.',
        ),
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _run(BuildContext context, WidgetRef ref, SyncPair pair) async {
    try {
      await ref.read(folderSyncRunnerProvider).start(pair.id);
      if (context.mounted) {
        showToneToast(
          context,
          message: 'Sync started.',
          type: ToneToastType.info,
        );
      }
    } on FolderSyncException catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: error.message,
          type: ToneToastType.error,
        );
      }
    } on Object catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: uiErrorMessage(
            error,
            fallback: 'The folder sync could not be started. Try again.',
          ),
          type: ToneToastType.error,
        );
      }
    }
  }

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    SyncPair pair,
  ) async {
    try {
      await ref.read(folderSyncRunnerProvider).cancel(pair.id);
    } on FolderSyncException catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: error.message,
          type: ToneToastType.error,
        );
      }
    } on Object catch (error) {
      if (context.mounted) {
        showToneToast(
          context,
          message: uiErrorMessage(
            error,
            fallback: 'The folder sync could not be cancelled. Try again.',
          ),
          type: ToneToastType.error,
        );
      }
    }
  }
}

/// Display label for one folder-sync endpoint (local path, else remote path).
/// A side that is not set up here shows its folder on the other device.
String folderSyncEndpointLabel(SyncEndpoint endpoint) {
  return endpoint.setUpPath ?? endpoint.localPath ?? endpoint.path;
}

/// The line of a pair that only another device runs.
String folderSyncSetUpLine(String device) =>
    'Set up on ${device.isEmpty ? 'another device' : device}';

class _PairRow extends StatelessWidget {
  const _PairRow({
    required this.pair,
    required this.fraction,
    this.statusLine,
    this.statusRole,
    required this.onTap,
    required this.onRun,
    required this.onCancel,
  });

  final SyncPair pair;
  final double? fraction;

  /// The row's own status line ("Sync stopped ·
  /// Can't read Documents", "Sync stopped · “Edits” is empty", "Waiting for
  /// “Backup” · try 2 of 3") and its colour; null for every other state.
  final String? statusLine;
  final ToneRole? statusRole;
  final VoidCallback onTap;
  final VoidCallback onRun;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final running =
        pair.status == SyncPairStatus.syncing ||
        pair.status == SyncPairStatus.scanning;
    final setUpOn = pair.setUpOn;
    final source = pair.sources.isEmpty
        ? '—'
        : _endpointLabel(pair.sources.first);
    final destination = pair.destinations.isEmpty
        ? '—'
        : _endpointLabel(pair.destinations.first);
    final statusColor = statusLine != null
        ? (statusRole ?? ToneRole.rose).accent(brightness)
        : switch (pair.status) {
            SyncPairStatus.conflict => ToneRole.amber.accent(brightness),
            SyncPairStatus.error => ToneRole.rose.accent(brightness),
            _ => mono.muted,
          };

    return InlineJobRegistration(
      jobIds: running ? ['folder-sync-${pair.id}'] : const <String>[],
      child: SizedBox(
        // Design a pair row is 96 px, with its text at the design's
        // absolute offsets so the status line runs clear of the run button.
        height: 96,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: quietTappable(
                onTap: onTap,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 16,
                      top: 30,
                      child: QuietGlyph(
                        'arrow-left-right',
                        size: 18,
                        color: mono.muted,
                      ),
                    ),
                    Positioned(
                      left: 46,
                      top: 13,
                      right: 96,
                      child: Text(
                        pair.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneRowTitle,
                      ),
                    ),
                    Positioned(
                      left: 46,
                      top: 35,
                      right: 96,
                      child: Text(
                        '$source → $destination',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneBody.copyWith(
                          fontSize: 12.5,
                          height: 16 / 12.5,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 46,
                      top: 71,
                      right: 64,
                      child: Text(
                        statusLine ??
                            (setUpOn != null
                                ? folderSyncSetUpLine(setUpOn)
                                : '${_modeLabel(pair.mode)} · '
                                      '${_statusLabel(pair)}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneBody.copyWith(
                          fontSize: 12.5,
                          height: 17 / 12.5,
                          color: statusColor,
                        ),
                      ),
                    ),
                    if (running)
                      Positioned(
                        left: 46,
                        top: 91,
                        right: 96,
                        child: ToneProgressBar(
                          value: fraction ?? 0,
                          indeterminate: fraction == null,
                          role: ToneRole.violet,
                          backgroundColor: mono.surface,
                          semanticLabel: 'Sync job progress',
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // The pair page turns it on for this device.
            if (setUpOn == null)
              Positioned(
                right: 64,
                top: 32,
                child: ToneIconButton(
                  icon: running ? 'square' : 'play',
                  tooltip: running ? 'Cancel' : 'Run now',
                  onPressed: running ? onCancel : onRun,
                ),
              ),
            Positioned(
              right: 18,
              top: 40,
              child: QuietGlyph('chevron-right', size: 16, color: mono.faint),
            ),
          ],
        ),
      ),
    );
  }

  static String _endpointLabel(SyncEndpoint endpoint) =>
      folderSyncEndpointLabel(endpoint);

  static String _modeLabel(SyncMode mode) => switch (mode) {
    SyncMode.copy => 'Copy',
    SyncMode.mirror => 'Mirror',
    SyncMode.move => 'Move',
    SyncMode.twoWay => 'Two-way',
  };

  static String _statusLabel(SyncPair pair) {
    return switch (pair.status) {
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
}
