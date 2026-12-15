import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../../folder_sync/application/folder_sync_scheduler.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import 'folder_sync_pair_detail_screen.dart';
import 'folder_sync_pair_edit_screen.dart';

class FolderSyncSection extends ConsumerStatefulWidget {
  const FolderSyncSection({
    super.key,
    required this.repository,
    this.showAction = true,
  });

  final RepositoryConfig repository;

  /// Draw the section's own "New pair" link; the desktop Folder sync screen
  /// puts it in the header instead.
  final bool showAction;

  @override
  ConsumerState<FolderSyncSection> createState() => _FolderSyncSectionState();
}

class _FolderSyncSectionState extends ConsumerState<FolderSyncSection> {
  StreamSubscription<List<SyncPair>>? _subscription;
  List<SyncPair> _pairs = const [];
  final Set<String> _pendingDeleteIds = <String>{};
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void dispose() {
    final subscription = _subscription;
    if (subscription != null) unawaited(subscription.cancel());
    super.dispose();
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
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!mounted) return;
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
    if (kIsWeb) {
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
        if (widget.showAction)
          Row(
            children: [
              const Expanded(child: ToneSectionLabel('Folder sync')),
              ToneLink(
                label: 'New pair',
                muted: true,
                onTap: () => _openEditor(context, ref),
              ),
            ],
          )
        else
          const ToneSectionLabel('Folder sync'),
        const SizedBox(height: 6),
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
                _PairRow(
                  pair: pair,
                  onTap: () => _openDetail(ref, pair),
                  onRun: () => _run(context, ref, pair),
                  onCancel: () => _cancel(context, ref, pair),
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

  Future<void> _openDetail(WidgetRef ref, SyncPair pair) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => FolderSyncPairDetailScreen(
          pair: pair,
          repository: widget.repository,
        ),
      ),
    );
    if (!mounted || deleted != true) return;
    // A3: the pair disappears at once; only the toast expiry commits the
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
        onCommit: () =>
            unawaited(_commitDelete(pair, pairs, scheduler, metadata)),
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
String folderSyncEndpointLabel(SyncEndpoint endpoint) {
  return endpoint.localPath ?? endpoint.path;
}

class _PairRow extends StatelessWidget {
  const _PairRow({
    required this.pair,
    required this.onTap,
    required this.onRun,
    required this.onCancel,
  });

  final SyncPair pair;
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
    final source = pair.sources.isEmpty
        ? '—'
        : _endpointLabel(pair.sources.first);
    final destination = pair.destinations.isEmpty
        ? '—'
        : _endpointLabel(pair.destinations.first);
    final statusColor = switch (pair.status) {
      SyncPairStatus.conflict => ToneRole.amber.accent(brightness),
      SyncPairStatus.error => ToneRole.rose.accent(brightness),
      _ => mono.muted,
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: quietTappable(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: QuietGlyph(
                        'arrow-left-right',
                        size: 18,
                        color: mono.muted,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(pair.name, style: context.toneRowTitle),
                          const SizedBox(height: 2),
                          Text(
                            '$source → $destination',
                            style: context.toneBody.copyWith(
                              fontSize: 12.5,
                              height: 16 / 12.5,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${_modeLabel(pair.mode)} · ${_statusLabel(pair)}',
                            style: context.toneBody.copyWith(
                              fontSize: 12.5,
                              height: 17 / 12.5,
                              color: statusColor,
                            ),
                          ),
                          if (running) ...[
                            const SizedBox(height: 8),
                            ToneProgressBar(
                              indeterminate: true,
                              role: ToneRole.violet,
                              backgroundColor: mono.surface,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: ToneIconButton(
            icon: running ? 'square' : 'play',
            tooltip: running ? 'Cancel' : 'Run now',
            onPressed: running ? onCancel : onRun,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: QuietGlyph('chevron-right', size: 16, color: mono.faint),
        ),
      ],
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
