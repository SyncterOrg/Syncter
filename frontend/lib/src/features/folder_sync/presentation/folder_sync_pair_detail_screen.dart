import 'dart:convert';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../application/folder_sync_runner.dart';
import '../application/folder_sync_scheduler.dart';
import '../data/folder_sync_metadata_sync_service.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_conflict.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import '../domain/sync_run.dart';
import 'folder_sync_pair_edit_screen.dart';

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
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _pair = widget.pair;
    _load();
  }

  Future<void> _load() async {
    final pair = await ref.read(syncPairServiceProvider).get(_pair.id);
    final run = await ref.read(syncPairServiceProvider).latestRun(_pair.id);
    if (!mounted) return;
    setState(() {
      if (pair != null) _pair = pair;
      _lastRun = run;
    });
  }

  Future<void> _run({bool dryRun = false}) async {
    var resync = false;
    var resyncMode = 'newer';
    if (_pair.mode == SyncMode.twoWay &&
        (_pair.lastRunId == null || _pair.needsResync)) {
      final choice = await _chooseResyncSide();
      if (choice == null) return;
      resync = true;
      resyncMode = choice;
    }

    setState(() => _busy = true);
    try {
      await ref
          .read(folderSyncRunnerProvider)
          .start(
            _pair.id,
            dryRun: dryRun,
            resync: resync,
            resyncMode: resyncMode,
          );
      await _load();
    } on FolderSyncException catch (error) {
      _show(error.message);
      await _load();
    } on Object catch (error) {
      _show(
        uiErrorMessage(
          error,
          fallback: 'Folder sync could not be completed. Try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _chooseResyncSide() async {
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('First two-way run'),
        content: const Text(
          'Choose which side wins files that changed on both sides during the '
          'initial resync. Later runs use the pair conflict policy.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop('newer'),
            child: const Text('Newer wins'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('path1'),
            child: const Text('Local wins'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('path2'),
            child: const Text('Remote wins'),
          ),
        ],
      ),
    );
  }

  Future<void> _cancel() async {
    setState(() => _busy = true);
    try {
      await ref.read(folderSyncRunnerProvider).cancel(_pair.id);
      await _load();
    } on Object catch (error) {
      _show(
        uiErrorMessage(
          error,
          fallback: 'Folder sync could not be completed. Try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete sync pair?'),
        content: const Text(
          'This removes the pair and its local run history. Files already on '
          'the backend are not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(syncPairServiceProvider).delete(_pair.id);
      await ref.read(folderSyncSchedulerProvider).refresh();
      unawaited(
        ref.read(folderSyncMetadataSyncServiceProvider).sync().catchError((
          Object error,
        ) {
          debugPrint('[FolderSyncPairDetail] metadata sync failed: $error');
          return const FolderSyncMetadataSyncResult(cloudUnavailable: true);
        }),
      );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      _show(
        uiErrorMessage(
          error,
          fallback: 'The sync pair could not be deleted. Try again.',
        ),
      );
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final running =
        _pair.status == SyncPairStatus.syncing ||
        _pair.status == SyncPairStatus.scanning;
    final source = _pair.sources.isEmpty
        ? '—'
        : (_pair.sources.first.localPath ?? _pair.sources.first.path);
    final destination = _pair.destinations.isEmpty
        ? '—'
        : _pair.destinations.first.path;

    return QuietPage(
      maxWidth: 760,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: _pair.name,
            subtitle:
                '${_modeLabel(_pair.mode)} · ${_statusLabel(_pair.status)}',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          _Fact(label: 'Source', value: source),
          _Fact(label: 'Destination', value: destination),
          _Fact(
            label: 'Include source folder',
            value: _pair.includeSourceFolder ? 'Yes' : 'No',
          ),
          _Fact(
            label: 'Max deletes',
            value: _pair.maxDeleteCount == 0
                ? 'Unlimited'
                : _pair.maxDeleteCount.toString(),
          ),
          _Fact(
            label: 'Trash',
            value: _pair.trashEnabled
                ? '${_pair.trashRetentionDays}-day retention'
                : 'Off',
          ),
          _Fact(label: 'Encryption', value: _pair.encryptionMode),
          const SizedBox(height: 20),
          if (_lastRun != null) _RunSummary(run: _lastRun!),
          const SizedBox(height: 20),
          _ConflictsList(pairId: _pair.id),
          const SizedBox(height: 20),
          Row(
            children: [
              if (running)
                FilledButton.icon(
                  onPressed: _busy ? null : _cancel,
                  icon: const QuietIcon('square', size: 18),
                  label: const Text('Cancel'),
                )
              else
                FilledButton.icon(
                  onPressed: _busy ? null : () => _run(),
                  icon: const QuietIcon('play', size: 18),
                  label: const Text('Run now'),
                ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: _busy || running ? null : () => _run(dryRun: true),
                child: const Text('Dry run'),
              ),
              const Spacer(),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => FolderSyncPairEditScreen(
                            repository: widget.repository,
                            pair: _pair,
                          ),
                        ),
                      ),
                child: const Text('Edit'),
              ),
              TextButton(
                onPressed: _busy ? null : _delete,
                child: const Text('Delete'),
              ),
            ],
          ),
          const SizedBox(height: 28),
          const QuietSectionLabel('Recent runs'),
          _RunsList(pairId: _pair.id),
          const SizedBox(height: 32),
        ],
      ),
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

class _ConflictsList extends ConsumerStatefulWidget {
  const _ConflictsList({required this.pairId});

  final String pairId;

  @override
  ConsumerState<_ConflictsList> createState() => _ConflictsListState();
}

class _ConflictsListState extends ConsumerState<_ConflictsList> {
  late Future<List<SyncConflict>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(syncPairServiceProvider).conflicts(widget.pairId);
  }

  void _reload() {
    setState(() {
      _future = ref.read(syncPairServiceProvider).conflicts(widget.pairId);
    });
  }

  Future<void> _dismiss(SyncConflict conflict) async {
    await ref
        .read(syncPairServiceProvider)
        .resolveConflict(conflict.id, 'dismissed');
    _reload();
  }

  Future<void> _resolve(SyncConflict conflict, String choice) async {
    try {
      await ref
          .read(folderSyncRunnerProvider)
          .resolveConflict(widget.pairId, conflict, choice);
      _reload();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Conflict resolved: $choice kept.')),
        );
      }
    } on FolderSyncException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on Object catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              uiErrorMessage(
                error,
                fallback: 'The conflict could not be resolved. Try again.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<SyncConflict>>(
      future: _future,
      builder: (context, snapshot) {
        final conflicts = (snapshot.data ?? const <SyncConflict>[])
            .where((conflict) => conflict.resolution == 'unresolved')
            .toList(growable: false);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const QuietSectionLabel('Conflicts'),
            if (conflicts.isEmpty)
              Text('No unresolved conflicts.', style: context.quietBodySm)
            else
              for (final conflict in conflicts)
                QuietRow(
                  title: conflict.path,
                  subtitle:
                      '${_side(conflict)} · ${conflict.resolution} · '
                      'resolve in the backend, then dismiss',
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Resolve conflict',
                    onSelected: (choice) {
                      if (choice == 'dismiss') {
                        _dismiss(conflict);
                      } else {
                        _resolve(conflict, choice);
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'local', child: Text('Keep local')),
                      PopupMenuItem(
                        value: 'remote',
                        child: Text('Keep remote'),
                      ),
                      PopupMenuItem(value: 'dismiss', child: Text('Dismiss')),
                    ],
                  ),
                ),
          ],
        );
      },
    );
  }

  String _side(SyncConflict conflict) {
    try {
      final decoded = jsonDecode(conflict.localMetaJson);
      if (decoded is Map && decoded['side'] != null) {
        return decoded['side'].toString();
      }
    } catch (_) {
      // fall through
    }
    return 'unknown side';
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 170, child: Text(label, style: context.quietHint)),
          Expanded(child: Text(value, style: context.quietBodySm)),
        ],
      ),
    );
  }
}

class _RunSummary extends StatelessWidget {
  const _RunSummary({required this.run});

  final SyncRun run;

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic> data = const {};
    try {
      final decoded = jsonDecode(run.statsJson);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Keep the summary minimal when stats are malformed.
    }
    final files = data['filesDone'] ?? data['filesTransferred'] ?? 0;
    final bytes = data['bytesDone'] ?? data['bytesTransferred'] ?? 0;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: context.quietHair),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Last run · ${run.status.wireValue}',
            style: context.quietTitleSm,
          ),
          const SizedBox(height: 6),
          Text(
            '$files files · ${_formatBytes(bytes)}',
            style: context.quietBodySm,
          ),
          if (run.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              run.errorMessage!,
              style: context.quietBodySm.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatBytes(Object? value) {
    final bytes = value is num ? value.toDouble() : 0;
    if (bytes < 1024) return '${bytes.toInt()} B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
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
          return Text('No runs yet.', style: context.quietBodySm);
        }
        return Column(
          children: [
            for (final run in runs)
              QuietRow(
                title: run.status.wireValue,
                subtitle: run.startedAt.toLocal().toString(),
                trailing: Text(run.mode.wireValue, style: context.quietHint),
              ),
          ],
        );
      },
    );
  }
}
