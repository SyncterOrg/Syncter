import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_metadata_cache_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';

/// Screen that lets users manage snapshots: delete (forget), apply retention
/// policies, and rewrite snapshots to exclude specific paths.
class SnapshotManageScreen extends ConsumerStatefulWidget {
  const SnapshotManageScreen({
    super.key,
    required this.repository,
    required this.group,
  });

  final RepositoryConfig repository;
  final SnapshotGroup group;

  @override
  ConsumerState<SnapshotManageScreen> createState() =>
      _SnapshotManageScreenState();
}

class _SnapshotManageScreenState extends ConsumerState<SnapshotManageScreen> {
  final Set<String> _selectedIds = {};
  bool _busy = false;

  // Retention policy fields
  int _keepLast = 0;
  int _keepDaily = 0;
  int _keepWeekly = 0;
  int _keepMonthly = 0;
  int _keepYearly = 0;

  late List<SnapshotSummary> _versions;

  @override
  void initState() {
    super.initState();
    _versions = List.of(widget.group.versions);
  }

  String get _password => widget.repository.password;

  RepositoryActionSupport get _manageSnapshotsSupport =>
      RepositoryCapabilities.operationsFor(widget.repository).manageSnapshots;

  bool get _canManageSnapshots => _manageSnapshotsSupport.isAvailable;

  String get _manageSnapshotsReason =>
      _manageSnapshotsSupport.unavailableReason ??
      RepositoryCapabilities.unsupportedMutationReason;

  Future<void> _invalidateRepositoryStats() async {
    await ref
        .read(repositoryMetadataStoreProvider)
        .removeRepositoryStats(widget.repository.id);
    ref.invalidate(repositoryStatsProvider(widget.repository));
  }

  // ── Forget selected ───────────────────────────────────────────────────

  Future<void> _forgetSelected() async {
    if (!_canManageSnapshots) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
      return;
    }
    if (_selectedIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete snapshots?'),
        content: Text(
          'This will permanently remove ${_selectedIds.length} snapshot(s). '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      await ffi.forgetSnapshots(
        snapshotIds: _selectedIds.toList(),
        password: _password,
      );
      await _invalidateRepositoryStats();
      if (!mounted) return;
      setState(() {
        _versions.removeWhere((v) => _selectedIds.contains(v.id));
        _selectedIds.clear();
      });
      ref.invalidate(repositorySnapshotsProvider(widget.repository));
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Snapshots deleted')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Retention policy ──────────────────────────────────────────────────

  Future<void> _applyPolicy({required bool dryRun}) async {
    if (!_canManageSnapshots) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
      return;
    }
    final policy = <String, dynamic>{};
    if (_keepLast > 0) policy['last'] = _keepLast;
    if (_keepDaily > 0) policy['daily'] = _keepDaily;
    if (_keepWeekly > 0) policy['weekly'] = _keepWeekly;
    if (_keepMonthly > 0) policy['monthly'] = _keepMonthly;
    if (_keepYearly > 0) policy['yearly'] = _keepYearly;

    if (policy.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Set at least one retention value')),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final result = await ffi.forgetByPolicy(
        password: _password,
        policy: policy,
        dryRun: dryRun,
      );
      if (!mounted) return;
      final removedRaw = result['removed'];
      final removed = removedRaw is List
          ? removedRaw.length
          : (removedRaw as num?)?.toInt() ?? 0;
      if (dryRun) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Dry run: $removed snapshot(s) would be removed'),
          ),
        );
      } else {
        await _invalidateRepositoryStats();
        if (!mounted) return;
        ref.invalidate(repositorySnapshotsProvider(widget.repository));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Removed $removed snapshot(s)')));
        // Refresh local list
        final snapshotsAsync = await ref.read(
          repositorySnapshotsProvider(widget.repository).future,
        );
        if (mounted) {
          setState(() {
            _versions = SnapshotGroup.groupSnapshots(snapshotsAsync)
                .where((g) => g.groupKey == widget.group.groupKey)
                .expand((g) => g.versions)
                .toList();
          });
        }
      }
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Rewrite ───────────────────────────────────────────────────────────

  Future<void> _rewriteSnapshot(SnapshotSummary snapshot) async {
    if (!_canManageSnapshots) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
      return;
    }
    final controller = TextEditingController();
    final paths = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Exclude paths'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: 'One path per line, e.g.:\n/home/user/.cache\n/tmp',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final lines = controller.text
                  .split('\n')
                  .map((l) => l.trim())
                  .where((l) => l.isNotEmpty)
                  .toList();
              Navigator.pop(ctx, lines);
            },
            child: const Text('Rewrite'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (paths == null || paths.isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      final ffi = ref.read(ffiRepositoryProvider);
      final result = await ffi.rewriteSnapshot(
        snapshotId: snapshot.id,
        excludePaths: paths,
        password: _password,
      );
      await _invalidateRepositoryStats();
      if (!mounted) return;
      final newId = result['new_snapshot_id'] as String? ?? '?';
      ref.invalidate(repositorySnapshotsProvider(widget.repository));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Rewritten → ${newId.substring(0, 8)}')),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Rewrite failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final canManageSnapshots = _canManageSnapshots;
    String fmtDate(DateTime dt) {
      final t = dt.toLocal();
      return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
          '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Snapshots'),
        actions: [
          if (_selectedIds.isNotEmpty)
            IconButton(
              tooltip: 'Delete selected',
              icon: Icon(Icons.delete_rounded, color: cs.error),
              onPressed: _busy ? null : _forgetSelected,
            ),
        ],
      ),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!canManageSnapshots)
                        Card(
                          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                          color: cs.secondaryContainer,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.info_outline_rounded,
                                  color: cs.onSecondaryContainer,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _manageSnapshotsReason,
                                    style: TextStyle(
                                      color: cs.onSecondaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      // ── Snapshot list ─────────────────────────────────────
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                        child: Text(
                          'Versions',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final v = _versions[index];
                    final selected = _selectedIds.contains(v.id);
                    return CheckboxListTile(
                      value: selected,
                      onChanged: canManageSnapshots
                          ? (val) {
                              setState(() {
                                if (val == true) {
                                  _selectedIds.add(v.id);
                                } else {
                                  _selectedIds.remove(v.id);
                                }
                              });
                            }
                          : null,
                      title: Text(
                        v.id.substring(0, 8),
                        style: context.codeTextStyle(
                          theme.textTheme.bodyMedium,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(fmtDate(v.time)),
                      secondary: IconButton(
                        tooltip: 'Rewrite (exclude paths)',
                        icon: const Icon(Icons.edit_note_rounded),
                        onPressed: canManageSnapshots
                            ? () => _rewriteSnapshot(v)
                            : null,
                      ),
                    );
                  }, childCount: _versions.length),
                ),
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 32),

                      // ── Retention policy ─────────────────────────────────
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          'Retention Policy',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'Apply a retention policy to automatically remove old snapshots.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _PolicyField(
                        label: 'Keep last',
                        value: _keepLast,
                        onChanged: (v) => setState(() => _keepLast = v),
                      ),
                      _PolicyField(
                        label: 'Keep daily',
                        value: _keepDaily,
                        onChanged: (v) => setState(() => _keepDaily = v),
                      ),
                      _PolicyField(
                        label: 'Keep weekly',
                        value: _keepWeekly,
                        onChanged: (v) => setState(() => _keepWeekly = v),
                      ),
                      _PolicyField(
                        label: 'Keep monthly',
                        value: _keepMonthly,
                        onChanged: (v) => setState(() => _keepMonthly = v),
                      ),
                      _PolicyField(
                        label: 'Keep yearly',
                        value: _keepYearly,
                        onChanged: (v) => setState(() => _keepYearly = v),
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            OutlinedButton(
                              onPressed: canManageSnapshots
                                  ? () => _applyPolicy(dryRun: true)
                                  : null,
                              child: const Text('Dry Run'),
                            ),
                            FilledButton(
                              onPressed: canManageSnapshots
                                  ? () => _applyPolicy(dryRun: false)
                                  : null,
                              child: const Text('Apply'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 80),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

// ── Retention policy number field ──────────────────────────────────────────

class _PolicyField extends StatelessWidget {
  const _PolicyField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label),
      trailing: SizedBox(
        width: 80,
        child: TextFormField(
          initialValue: value == 0 ? '' : value.toString(),
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            hintText: '0',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onChanged: (text) {
            final n = int.tryParse(text) ?? 0;
            onChanged(n);
          },
        ),
      ),
    );
  }
}
