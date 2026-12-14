import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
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

  /// The repository and operation kind behind [_busy], for Cancel.
  (FFIRepository, String)? _running;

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

  /// A handle connected to this screen's repository. The shared instance
  /// points at whatever another screen connected last, and these calls
  /// delete versions.
  Future<FFIRepository> _thisRepository() async =>
      (await ref
              .read(selectedRepositorySessionFacadeProvider)
              .connectRepository(widget.repository))
          .ffiRepository;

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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
      return;
    }
    if (_selectedIds.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete versions?'),
        content: Text(
          'This will permanently remove ${_selectedIds.length} version(s). '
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
      final ffi = await _thisRepository();
      _running = (ffi, EngineOperation.forget);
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Versions deleted')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              e,
              fallback: 'The versions could not be loaded. Try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Retention policy ──────────────────────────────────────────────────

  Map<String, dynamic> _retentionPolicyMap() {
    final policy = <String, dynamic>{};
    if (_keepLast > 0) policy['last'] = _keepLast;
    if (_keepDaily > 0) policy['daily'] = _keepDaily;
    if (_keepWeekly > 0) policy['weekly'] = _keepWeekly;
    if (_keepMonthly > 0) policy['monthly'] = _keepMonthly;
    if (_keepYearly > 0) policy['yearly'] = _keepYearly;
    return policy;
  }

  int _removedCount(Map<String, dynamic> result) {
    final removedRaw = result['removed'];
    return removedRaw is List
        ? removedRaw.length
        : (removedRaw as num?)?.toInt() ?? 0;
  }

  Future<bool> _confirmPolicyRemoval(Map<String, dynamic> policy) async {
    final ffi = await _thisRepository();
    _running = (ffi, EngineOperation.forget);
    setState(() => _busy = true);
    var removed = 0;
    try {
      final preview = await ffi.forgetByPolicy(
        password: _password,
        policy: policy,
        dryRun: true,
      );
      removed = _removedCount(preview);
    } on Exception catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              e,
              fallback: 'The retention preview failed. Nothing was removed.',
            ),
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }

    if (!mounted) return false;
    if (removed == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No versions match this policy')),
      );
      return false;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove $removed version(s)?'),
        content: Text(
          'This retention policy will permanently remove $removed version(s). '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _applyPolicy({required bool dryRun}) async {
    if (!_canManageSnapshots) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
      return;
    }
    final policy = _retentionPolicyMap();
    if (policy.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Set at least one retention value')),
      );
      return;
    }

    if (!dryRun) {
      final confirmed = await _confirmPolicyRemoval(policy);
      if (!confirmed || !mounted) return;
    }

    setState(() => _busy = true);
    try {
      final ffi = await _thisRepository();
      _running = (ffi, EngineOperation.forget);
      final result = await ffi.forgetByPolicy(
        password: _password,
        policy: policy,
        dryRun: dryRun,
      );
      if (!mounted) return;
      final removed = _removedCount(result);
      if (dryRun) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Dry run: $removed version(s) would be removed'),
          ),
        );
      } else {
        await _invalidateRepositoryStats();
        if (!mounted) return;
        ref.invalidate(repositorySnapshotsProvider(widget.repository));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Removed $removed version(s)')));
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              e,
              fallback: 'The versions could not be loaded. Try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Rewrite ───────────────────────────────────────────────────────────

  Future<void> _rewriteSnapshot(SnapshotSummary snapshot) async {
    if (!_canManageSnapshots) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_manageSnapshotsReason)));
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
      final ffi = await _thisRepository();
      _running = (ffi, EngineOperation.rewrite);
      await ffi.rewriteSnapshot(
        snapshotId: snapshot.id,
        excludePaths: paths,
        password: _password,
      );
      await _invalidateRepositoryStats();
      if (!mounted) return;
      ref.invalidate(repositorySnapshotsProvider(widget.repository));
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Version rewritten')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              e,
              fallback: 'The version could not be rewritten. Try again.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canManageSnapshots = _canManageSnapshots;
    final versionCount = _versions.length;
    final versionLabel = versionCount == 1 ? 'version' : 'versions';

    return QuietPage(
      maxWidth: 720,
      vertical: 48,
      scrollable: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Manage versions',
            subtitle: '$versionCount $versionLabel · ${widget.repository.name}',
            compactTitle: true,
            onBack: () => Navigator.of(context).maybePop(),
            actions: [
              if (_selectedIds.isNotEmpty)
                TextButton(
                  onPressed: _busy ? null : _forgetSelected,
                  style: TextButton.styleFrom(
                    foregroundColor: cs.error,
                    textStyle: context.quietLinkStyle.copyWith(color: cs.error),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text('Delete ${_selectedIds.length}'),
                ),
            ],
          ),
          const SizedBox(height: 36),
          if (!canManageSnapshots) ...[
            Text(
              _manageSnapshotsReason,
              style: context.quietBodySm.copyWith(color: cs.error),
            ),
            const SizedBox(height: 24),
          ],
          Expanded(
            child: _busy
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        QuietLink(
                          label: 'Cancel',
                          onTap: () {
                            final running = _running;
                            if (running != null) {
                              running.$1.cancelOperation(running.$2);
                            }
                          },
                        ),
                      ],
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      const QuietSectionLabel('Versions'),
                      if (versionCount == 0)
                        const QuietEmptyState(
                          title: 'No versions',
                          body: 'This backup has no versions.',
                        )
                      else
                        for (var index = 0; index < versionCount; index++)
                          _ManageVersionRow(
                            version: _versions[index],
                            dateLabel: _formatSnapshotDate(
                              _versions[index].time,
                            ),
                            selected: _selectedIds.contains(
                              _versions[index].id,
                            ),
                            enabled: canManageSnapshots,
                            isLast: index == versionCount - 1,
                            onSelected: (value) {
                              setState(() {
                                final id = _versions[index].id;
                                if (value == true) {
                                  _selectedIds.add(id);
                                } else {
                                  _selectedIds.remove(id);
                                }
                              });
                            },
                            onRewrite: () => _rewriteSnapshot(_versions[index]),
                          ),
                      const SizedBox(height: 40),

                      // ── Retention policy ─────────────────────────────────
                      const QuietSectionLabel('Retention policy'),
                      Text(
                        'Applying a policy permanently deletes versions outside it.',
                        style: context.quietHint,
                      ),
                      const SizedBox(height: 16),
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
                      const SizedBox(height: 20),
                      QuietLink(
                        label: 'Dry run first',
                        onTap: canManageSnapshots
                            ? () => _applyPolicy(dryRun: true)
                            : null,
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: 240,
                          child: QuietPrimaryButton(
                            label: 'Apply policy',
                            busy: _busy,
                            onPressed: canManageSnapshots
                                ? () => _applyPolicy(dryRun: false)
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  String _formatSnapshotDate(DateTime time) {
    final t = time.toLocal();
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}

class _ManageVersionRow extends StatelessWidget {
  final SnapshotSummary version;
  final String dateLabel;
  final bool selected;
  final bool enabled;
  final bool isLast;
  final ValueChanged<bool?> onSelected;
  final VoidCallback onRewrite;

  const _ManageVersionRow({
    required this.version,
    required this.dateLabel,
    required this.selected,
    required this.enabled,
    required this.isLast,
    required this.onSelected,
    required this.onRewrite,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.quietHair),
          bottom: isLast
              ? BorderSide(color: context.quietHair)
              : BorderSide.none,
        ),
      ),
      child: CheckboxListTile(
        value: selected,
        onChanged: enabled ? onSelected : null,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        title: Text(
          formatVersionTime(context, version.time),
          style: context.codeTextStyle(
            context.quietBodySm.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: context.quietInk,
            ),
          ),
        ),
        subtitle: Text(
          dateLabel,
          style: context.quietBodySm.copyWith(fontSize: 12.5),
        ),
        secondary: IconButton(
          tooltip: 'Rewrite (exclude paths)',
          icon: QuietIcon('pencil', size: 18, color: context.quietMuted),
          onPressed: enabled ? onRewrite : null,
        ),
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
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: context.quietBody.copyWith(fontSize: 14)),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 88,
            child: TextFormField(
              initialValue: value == 0 ? '' : value.toString(),
              keyboardType: TextInputType.number,
              textAlign: TextAlign.end,
              style: context.quietBodySm.copyWith(
                fontSize: 14,
                color: context.quietInk,
              ),
              decoration: InputDecoration(
                hintText: '0',
                isDense: true,
                hintStyle: context.quietHint,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: context.quietHair),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: context.quietMuted),
                ),
              ),
              onChanged: (text) {
                final n = int.tryParse(text) ?? 0;
                onChanged(n);
              },
            ),
          ),
        ],
      ),
    );
  }
}
