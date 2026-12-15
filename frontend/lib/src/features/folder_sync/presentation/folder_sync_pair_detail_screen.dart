import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/time_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/presentation/sync_tone_ui.dart';
import '../application/folder_sync_runner.dart';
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
      if (mounted) setState(() => _busy = false);
    }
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
    // D-29 → A3: the caller removes the row at once and shows the Undo toast;
    // only its expiry commits the delete.
    Navigator.of(context).pop(true);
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
        : (_pair.sources.first.localPath ?? _pair.sources.first.path);
    final destination = _pair.destinations.isEmpty
        ? '—'
        : _pair.destinations.first.path;

    return QuietPage(
      maxWidth: 1192,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: _pair.name,
            subtitle:
                '${_modeLabel(_pair.mode)} · ${_statusLabel(_pair.status)}',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 860;
              final details = <Widget>[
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
                if (_lastRun != null) ...[
                  const SizedBox(height: 16),
                  _RunSummary(run: _lastRun!),
                ],
                if (!wide) ...[
                  const SizedBox(height: 20),
                  _ConflictsList(pairId: _pair.id),
                ],
                const SizedBox(height: 20),
                _buildActions(running),
                const SizedBox(height: 8),
                _buildEditDelete(),
                const SizedBox(height: 28),
                const ToneSectionLabel('Recent runs'),
                _RunsList(pairId: _pair.id),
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
                  const SizedBox(width: 32),
                  Expanded(child: _ConflictsList(pairId: _pair.id)),
                ],
              );
            },
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildActions(bool running) {
    return Row(
      children: [
        Expanded(
          child: running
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
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ToneButton(
            label: 'Dry run',
            kind: ToneButtonKind.secondary,
            expand: true,
            onPressed: _busy || running ? null : () => _run(dryRun: true),
          ),
        ),
      ],
    );
  }

  Widget _buildEditDelete() {
    return ToneGroupCard(
      children: [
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
          onTap: _busy
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FolderSyncPairEditScreen(
                      repository: widget.repository,
                      pair: _pair,
                    ),
                  ),
                ),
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
            SyncFactRow(label: 'Pair', value: widget.pairName),
            SyncFactRow(label: 'Mode', value: widget.modeLabel),
            SyncFactRow(label: 'Last run', value: widget.lastRunLabel),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        showToneToast(
          context,
          message: 'Conflict resolved: $choice kept.',
          type: ToneToastType.success,
        );
      }
    } on FolderSyncException catch (error) {
      if (mounted) {
        showToneToast(
          context,
          message: error.message,
          type: ToneToastType.error,
        );
      }
    } on Object catch (error) {
      if (mounted) {
        showToneToast(
          context,
          message: uiErrorMessage(
            error,
            fallback: 'The conflict could not be resolved. Try again.',
          ),
          type: ToneToastType.error,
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToneSectionLabel('Conflicts'),
            if (conflicts.isEmpty)
              Text(
                'No unresolved conflicts.',
                style: context.toneBody.copyWith(fontSize: 13),
              )
            else
              ToneGroupCard(
                children: [
                  for (final conflict in conflicts)
                    _ConflictRow(
                      conflict: conflict,
                      onSelected: (choice) {
                        if (choice == 'dismiss') {
                          _dismiss(conflict);
                        } else {
                          _resolve(conflict, choice);
                        }
                      },
                    ),
                ],
              ),
          ],
        );
      },
    );
  }

  static String _side(SyncConflict conflict) {
    try {
      final decoded = jsonDecode(conflict.localMetaJson);
      if (decoded is Map && decoded['side'] != null) {
        return decoded['side'].toString();
      }
    } catch (_) {
      // fall through
    }
    return 'unknown';
  }

  static String _capitalize(String value) {
    if (value.isEmpty) return value;
    return '${value[0].toUpperCase()}${value.substring(1)}';
  }
}

class _ConflictRow extends StatelessWidget {
  const _ConflictRow({required this.conflict, required this.onSelected});

  final SyncConflict conflict;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final side = _ConflictsListState._capitalize(
      _ConflictsListState._side(conflict),
    );
    final resolution = _ConflictsListState._capitalize(conflict.resolution);
    return Container(
      constraints: const BoxConstraints(minHeight: 84),
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(conflict.path, style: context.toneRowTitle),
                const SizedBox(height: 2),
                Text(
                  '$side side · $resolution',
                  style: context.toneBody.copyWith(
                    fontSize: 12.5,
                    height: 17 / 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Resolve conflict',
            padding: EdgeInsets.zero,
            onSelected: onSelected,
            color: mono.tab,
            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(ToneRadius.floating),
              side: BorderSide(color: mono.line),
            ),
            constraints: const BoxConstraints(minWidth: 240),
            icon: QuietIcon('ellipsis', size: 20, color: mono.ink),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'local',
                height: 44,
                child: _ConflictMenuItem(icon: 'laptop', label: 'Keep local'),
              ),
              PopupMenuItem(
                value: 'remote',
                height: 44,
                child: _ConflictMenuItem(icon: 'cloud', label: 'Keep remote'),
              ),
              PopupMenuItem(
                value: 'dismiss',
                height: 44,
                child: _ConflictMenuItem(icon: 'x', label: 'Dismiss'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConflictMenuItem extends StatelessWidget {
  const _ConflictMenuItem({required this.icon, required this.label});

  final String icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Row(
      children: [
        QuietGlyph(icon, size: 18, color: mono.ink),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 14.5,
            height: 20 / 14.5,
            color: mono.ink,
          ),
        ),
      ],
    );
  }
}

class _RunSummary extends StatelessWidget {
  const _RunSummary({required this.run});

  final SyncRun run;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    Map<String, dynamic> data = const {};
    try {
      final decoded = jsonDecode(run.statsJson);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Keep the summary minimal when stats are malformed.
    }
    final files = data['filesDone'] ?? data['filesTransferred'] ?? 0;
    final bytes = data['bytesDone'] ?? data['bytesTransferred'] ?? 0;
    final running = run.status == SyncRunStatus.running;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Last run · ${_runTitle(run)}', style: context.toneRowTitle),
          const SizedBox(height: 2),
          Text(
            '$files files · ${_formatBytes(bytes)}',
            style: context.toneBody.copyWith(fontSize: 13),
          ),
          if (run.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              run.errorMessage!,
              style: context.toneBody.copyWith(
                fontSize: 12.5,
                color: mono.danger,
              ),
            ),
          ],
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
    );
  }

  static String _runTitle(SyncRun run) {
    if (run.dryRun && run.status == SyncRunStatus.success) {
      return 'Dry run succeeded';
    }
    return _statusWord(run.status);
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
          return Text(
            'No runs yet.',
            style: context.toneBody.copyWith(fontSize: 13),
          );
        }
        return ToneGroupCard(
          children: [
            for (final run in runs)
              ToneListRow(
                title: run.dryRun
                    ? 'Dry run · ${_statusWord(run.status)}'
                    : _statusWord(run.status),
                subtitle: _formatRunDate(run.startedAt),
                trailing: Text(
                  _modeLabel(run.mode),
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

String _statusWord(SyncRunStatus status) => switch (status) {
  SyncRunStatus.queued => 'Queued',
  SyncRunStatus.running => 'Running',
  SyncRunStatus.success => 'Succeeded',
  SyncRunStatus.failed => 'Failed',
  SyncRunStatus.cancelled => 'Cancelled',
  SyncRunStatus.interrupted => 'Interrupted',
};
