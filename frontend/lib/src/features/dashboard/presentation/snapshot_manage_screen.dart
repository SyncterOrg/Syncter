import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_sidebar.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/job_results.dart';
import '../../activity/presentation/desktop_sidebar.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_metadata_cache_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_group.dart';
import '../domain/snapshot_summary.dart';
import 'tone_pushed_action_header.dart';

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
  late int _initialVersionCount;

  @override
  void initState() {
    super.initState();
    _versions = List.of(widget.group.versions);
    _initialVersionCount = widget.group.versions.length;
  }

  String get _backupId => widget.repository.id;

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

  Future<void> _invalidateRepositoryStatsWith(
    ProviderContainer container,
    RepositoryMetadataStore store,
    RepositoryConfig repository,
  ) async {
    await store.removeRepositoryStats(repository.id);
    try {
      // All of them: another screen can hold this backup under an older name or rules.
      container.invalidate(repositoryStatsProvider);
    } on Object catch (error) {
      debugPrint('[SnapshotManageScreen] stats invalidation skipped: $error');
    }
  }

  void _invalidateSnapshotsWith(
    ProviderContainer container,
    RepositoryConfig repository,
  ) {
    try {
      container.invalidate(repositorySnapshotsProvider);
    } on Object catch (error) {
      debugPrint(
        '[SnapshotManageScreen] snapshots invalidation skipped: $error',
      );
    }
  }

  /// Says how a job of this screen ended, also when the person left it.
  void _tell(
    ProviderContainer container,
    String message, {
    String? sub,
    required ToneToastType type,
  }) {
    if (mounted) {
      showToneToast(context, message: message, sub: sub, type: type);
      return;
    }
    unawaited(
      container
          .read(jobResultsProvider.notifier)
          .report(message: message, sub: sub, type: type),
    );
  }

  void _restoreVersions(List<SnapshotSummary> removed) {
    for (final snapshot in removed) {
      if (_versions.every((item) => item.id != snapshot.id)) {
        _versions.add(snapshot);
      }
    }
    _versions.sort((a, b) => b.time.compareTo(a.time));
  }

  // ── Forget selected (→ undo) ─────────────────────────────────

  Future<void> _forgetSelected() async {
    if (!_canManageSnapshots) {
      showToneToast(
        context,
        message: _manageSnapshotsReason,
        type: ToneToastType.warning,
      );
      return;
    }
    if (_selectedIds.isEmpty) return;
    await _forget(
      _versions.where((version) => _selectedIds.contains(version.id)).toList(),
    );
  }

  Future<void> _forget(List<SnapshotSummary> removed) async {
    final ids = [for (final version in removed) version.id];
    final facade = ref.read(selectedRepositorySessionFacadeProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final store = ref.read(repositoryMetadataStoreProvider);
    final repository = widget.repository;

    // The UI acts at once; the irreversible call waits for the toast
    // window to expire, and Undo puts the rows back without touching storage.
    setState(() {
      _selectedIds.removeAll(ids);
      _versions.removeWhere((version) => ids.contains(version.id));
    });
    await showUndoToast(
      context,
      message: 'Versions deleted',
      icon: 'trash',
      duration: const Duration(seconds: 5),
      onUndo: () {
        if (!mounted) return;
        setState(() => _restoreVersions(removed));
      },
      onCommit: () => _commitForget(
        ids,
        removed,
        facade,
        container,
        store,
        repository,
        repository.id,
      ),
    );
  }

  Future<void> _commitForget(
    List<String> ids,
    List<SnapshotSummary> removed,
    SelectedRepositorySessionFacade facade,
    ProviderContainer container,
    RepositoryMetadataStore store,
    RepositoryConfig repository,
    String backupId,
  ) async {
    if (mounted) setState(() => _busy = true);
    try {
      final ffi = (await facade.connectRepository(repository)).ffiRepository;
      _running = (ffi, EngineOperation.forget);
      await ffi.forgetSnapshots(snapshotIds: ids, backupId: backupId);
      await _invalidateRepositoryStatsWith(container, store, repository);
      _invalidateSnapshotsWith(container, repository);
    } on Exception catch (e) {
      _invalidateSnapshotsWith(container, repository);
      if (mounted) setState(() => _restoreVersions(removed));
      _tell(
        container,
        uiErrorMessage(
          e,
          fallback: 'The versions could not be deleted. Try again.',
        ),
        type: ToneToastType.error,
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

  /// The policy is for the versions on this screen, not for the other folders
  /// and devices of the backup. A list grouped by host or tag has no paths of
  /// its own, so its versions are named one by one.
  Map<String, dynamic> get _groupFilter => widget.group.paths.isEmpty
      ? {
          'ids': [for (final version in widget.group.versions) version.id],
        }
      : {'host': widget.group.hostname, 'paths': widget.group.paths};

  int _removedCount(Map<String, dynamic> result) {
    final removedRaw = result['removed'];
    return removedRaw is List
        ? removedRaw.length
        : (removedRaw as num?)?.toInt() ?? 0;
  }

  List<String> _removedIds(Map<String, dynamic> result) {
    final removedRaw = result['removed'];
    if (removedRaw is List) {
      return removedRaw.map((item) => item.toString()).toList();
    }
    return const [];
  }

  Future<(FFIRepository, List<String>, int)?> _confirmPolicyRemoval(
    Map<String, dynamic> policy,
  ) async {
    FFIRepository ffi;
    try {
      ffi = await _thisRepository();
    } on Exception catch (e) {
      if (!mounted) return null;
      showToneToast(
        context,
        message: uiErrorMessage(
          e,
          fallback: 'The retention preview failed. Nothing was removed.',
        ),
        type: ToneToastType.error,
      );
      return null;
    }
    _running = (ffi, EngineOperation.forget);
    if (mounted) setState(() => _busy = true);
    var removed = 0;
    var removedIds = <String>[];
    try {
      final preview = await ffi.forgetByPolicy(
        backupId: _backupId,
        policy: policy,
        filter: _groupFilter,
        dryRun: true,
      );
      removed = _removedCount(preview);
      removedIds = _removedIds(preview);
    } on Exception catch (e) {
      if (!mounted) return null;
      showToneToast(
        context,
        message: uiErrorMessage(
          e,
          fallback: 'The retention preview failed. Nothing was removed.',
        ),
        type: ToneToastType.error,
      );
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }

    if (!mounted) return null;
    if (removed == 0) {
      showToneToast(
        context,
        message: 'No versions match this policy',
        type: ToneToastType.info,
      );
      return null;
    }

    // Review sheet (keep rows + Versions removed), then commit.
    final confirmed = await showToneSheet<bool>(
      context,
      title: 'Remove $removed version(s)?',
      subtitle:
          'This retention policy will permanently remove $removed version(s). '
          'This cannot be undone.',
      builder: (sheetContext) {
        final rows = <Widget>[
          if (_keepLast > 0)
            ToneValueRow(label: 'Keep last', value: '$_keepLast'),
          if (_keepDaily > 0)
            ToneValueRow(label: 'Keep daily', value: '$_keepDaily'),
          if (_keepWeekly > 0)
            ToneValueRow(label: 'Keep weekly', value: '$_keepWeekly'),
          if (_keepMonthly > 0)
            ToneValueRow(label: 'Keep monthly', value: '$_keepMonthly'),
          if (_keepYearly > 0)
            ToneValueRow(label: 'Keep yearly', value: '$_keepYearly'),
          ToneValueRow(
            label: 'Versions removed',
            value: '$removed versions',
            danger: true,
          ),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneGroupCard(children: rows),
            const SizedBox(height: 24),
            ToneButton(
              label: 'Remove',
              kind: ToneButtonKind.danger,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(true),
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: 'Not now',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(false),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return null;
    return (ffi, removedIds, removed);
  }

  Future<void> _applyPolicy({required bool dryRun}) async {
    if (!_canManageSnapshots) {
      showToneToast(
        context,
        message: _manageSnapshotsReason,
        type: ToneToastType.warning,
      );
      return;
    }
    final policy = _retentionPolicyMap();
    if (policy.isEmpty) {
      showToneToast(
        context,
        message: 'Set at least one retention value',
        type: ToneToastType.warning,
      );
      return;
    }

    if (dryRun) {
      await _runForgetByPolicy(policy: policy, dryRun: true);
      return;
    }

    final confirmed = await _confirmPolicyRemoval(policy);
    if (confirmed == null || !mounted) return;
    final (ffi, removedIds, removed) = confirmed;
    final container = ProviderScope.containerOf(context, listen: false);
    final store = ref.read(repositoryMetadataStoreProvider);
    final repository = widget.repository;
    final removedVersions = removedIds.isEmpty
        ? const <SnapshotSummary>[]
        : _versions
              .where((version) => removedIds.contains(version.id))
              .toList();
    if (removedVersions.isNotEmpty) {
      final ids = removedVersions.map((version) => version.id).toSet();
      setState(() => _versions.removeWhere((v) => ids.contains(v.id)));
    }
    // Undo toast: the irreversible retention run waits for the 5 s window.
    await showUndoToast(
      context,
      message: 'Removed $removed version(s)',
      icon: 'trash',
      duration: const Duration(seconds: 5),
      onUndo: () {
        if (!mounted) return;
        setState(() => _restoreVersions(removedVersions));
      },
      onCommit: () => _applyPolicyWithFfi(
        policy: policy,
        dryRun: false,
        ffi: ffi,
        container: container,
        store: store,
        repository: repository,
        backupId: repository.id,
        optimisticRemoved: removedVersions,
      ),
    );
  }

  Future<void> _runForgetByPolicy({
    required Map<String, dynamic> policy,
    required bool dryRun,
  }) async {
    FFIRepository ffi;
    try {
      ffi = await _thisRepository();
    } on Exception catch (e) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          e,
          fallback: 'The versions could not be loaded. Try again.',
        ),
        type: ToneToastType.error,
      );
      return;
    }
    if (!mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final store = ref.read(repositoryMetadataStoreProvider);
    final repository = widget.repository;
    await _applyPolicyWithFfi(
      policy: policy,
      dryRun: dryRun,
      ffi: ffi,
      container: container,
      store: store,
      repository: repository,
      backupId: repository.id,
    );
  }

  Future<void> _applyPolicyWithFfi({
    required Map<String, dynamic> policy,
    required bool dryRun,
    required FFIRepository ffi,
    required ProviderContainer container,
    required RepositoryMetadataStore store,
    required RepositoryConfig repository,
    required String backupId,
    List<SnapshotSummary> optimisticRemoved = const [],
  }) async {
    if (mounted) setState(() => _busy = true);
    try {
      _running = (ffi, EngineOperation.forget);
      final result = await ffi.forgetByPolicy(
        backupId: backupId,
        policy: policy,
        filter: _groupFilter,
        dryRun: dryRun,
      );
      final removed = _removedCount(result);
      if (dryRun) {
        if (!mounted) return;
        showToneToast(
          context,
          message: 'Dry run: $removed version(s) would be removed',
          type: ToneToastType.info,
        );
      } else {
        await _invalidateRepositoryStatsWith(container, store, repository);
        _invalidateSnapshotsWith(container, repository);
        if (!mounted) return;
        final snapshots = await container.read(
          repositorySnapshotsProvider(repository).future,
        );
        final left = {for (final snapshot in snapshots) snapshot.id};
        if (mounted) {
          setState(() => _versions.retainWhere((v) => left.contains(v.id)));
        }
      }
    } on Exception catch (e) {
      _invalidateSnapshotsWith(container, repository);
      if (mounted && optimisticRemoved.isNotEmpty) {
        setState(() => _restoreVersions(optimisticRemoved));
      }
      _tell(
        container,
        uiErrorMessage(
          e,
          fallback: dryRun
              ? 'The retention preview failed. Nothing was removed.'
              : 'The versions could not be deleted. Try again.',
        ),
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Rewrite (input sheet, then review sheet) ───────────────────

  Future<void> _rewriteSnapshot(SnapshotSummary snapshot) async {
    if (!_canManageSnapshots) {
      showToneToast(
        context,
        message: _manageSnapshotsReason,
        type: ToneToastType.warning,
      );
      return;
    }
    final paths = await showToneSheet<List<String>>(
      context,
      title: 'Exclude paths',
      subtitle: 'One path per line, e.g.: /home/user/.cache /tmp',
      builder: (_) => const _ExcludePathsSheet(),
    );
    if (paths == null || paths.isEmpty || !mounted) return;

    final confirmed = await showToneSheet<bool>(
      context,
      title: 'Rewrite this version?',
      subtitle:
          'Makes a copy of this version without these paths. Delete the '
          'original version to remove them.',
      builder: (sheetContext) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneGroupCard(
              children: [
                ToneValueRow(
                  label: 'Version',
                  value: formatVersionTime(sheetContext, snapshot.time),
                ),
                ToneValueRow(
                  label: 'Excludes',
                  value:
                      '${paths.length} ${paths.length == 1 ? 'path' : 'paths'}',
                ),
                ToneValueRow(
                  label: 'From',
                  value: widget.group.displayLabel,
                  chevron: true,
                ),
              ],
            ),
            const SizedBox(height: 24),
            ToneButton(
              label: 'Rewrite',
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(true),
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: 'Not now',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: () => Navigator.of(sheetContext).pop(false),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    final container = ProviderScope.containerOf(context, listen: false);
    final store = ref.read(repositoryMetadataStoreProvider);
    final repository = widget.repository;
    var offerDelete = false;
    setState(() => _busy = true);
    try {
      final ffi = await _thisRepository();
      _running = (ffi, EngineOperation.rewrite);
      final result = await ffi.rewriteSnapshot(
        snapshotId: snapshot.id,
        excludePaths: paths,
        backupId: repository.id,
      );
      await _invalidateRepositoryStatsWith(container, store, repository);
      _invalidateSnapshotsWith(container, repository);
      if (mounted) {
        offerDelete = true;
        final copyId = result['new_snapshot_id'] as String? ?? '';
        if (copyId.isNotEmpty) {
          _initialVersionCount++;
          _restoreVersions([snapshot.copyWith(id: copyId)]);
        }
      } else {
        _tell(
          container,
          'Copy made without these paths',
          sub: 'The original version still has them until you delete it.',
          type: ToneToastType.success,
        );
      }
    } on Exception catch (e) {
      // The engine names the paths that this version does not have.
      final missing = e is FfiException && e.code == 'PATH_NOT_FOUND';
      _tell(
        container,
        missing
            ? 'No copy was made'
            : uiErrorMessage(
                e,
                fallback: 'The copy could not be made. Try again.',
              ),
        sub: missing ? e.message : null,
        type: ToneToastType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (offerDelete && mounted) await _offerToDeleteOriginal(snapshot);
  }

  /// The copy and the original look the same in the list, so the question comes now,
  /// while it is known which one is the original.
  Future<void> _offerToDeleteOriginal(SnapshotSummary original) async {
    final delete = await showToneSheet<bool>(
      context,
      title: 'Delete the original version?',
      subtitle:
          'The copy without these paths is saved. The original version still '
          'has them.',
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneGroupCard(
            children: [
              ToneValueRow(
                label: 'Original version',
                value: formatVersionTime(sheetContext, original.time),
              ),
            ],
          ),
          const SizedBox(height: 24),
          ToneButton(
            label: 'Delete original',
            kind: ToneButtonKind.danger,
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(true),
          ),
          const SizedBox(height: 8),
          ToneButton(
            label: 'Keep both',
            kind: ToneButtonKind.quiet,
            expand: true,
            onPressed: () => Navigator.of(sheetContext).pop(false),
          ),
        ],
      ),
    );
    if (delete == true && mounted) await _forget([original]);
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final canManageSnapshots = _canManageSnapshots;
    final versionCount = _versions.length;
    final versionLabel = versionCount == 1 ? 'version' : 'versions';
    final deletedAny = versionCount < _initialVersionCount;
    final wide = MediaQuery.sizeOf(context).width >= toneTwoColumnBreakpoint;

    final cancelButton = _running == null
        ? null
        : ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            compact: true,
            onPressed: () {
              final running = _running;
              if (running != null) {
                running.$1.cancelOperation(running.$2);
              }
            },
          );

    final versionsSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: ToneCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ToneProgressBar(
                    indeterminate: true,
                    role: ToneRole.device,
                    height: 4,
                    semanticLabel: 'Working',
                  ),
                  if (cancelButton != null) ...[
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerLeft, child: cancelButton),
                  ],
                ],
              ),
            ),
          ),
        const ToneSectionHeader('Versions'),
        const SizedBox(height: 8),
        if (versionCount == 0)
          const ToneEmptyState(
            subject: ToneIllustrationSubject.first,
            title: 'No versions',
            body: 'This backup has no versions.',
          )
        else
          ToneGroupCard(
            children: [
              for (var index = 0; index < versionCount; index++)
                _ManageVersionRow(
                  version: _versions[index],
                  dateLabel: _formatSnapshotDate(_versions[index].time),
                  selected: _selectedIds.contains(_versions[index].id),
                  enabled: canManageSnapshots,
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
            ],
          ),
      ],
    );

    final retentionSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionHeader('Retention policy'),
        const SizedBox(height: 8),
        Text(
          'Applying a policy permanently deletes versions outside it.',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            height: 17 / 12,
            color: context.mono.muted,
          ),
        ),
        SizedBox(height: wide ? 23 : 7),
        ToneGroupCard(
          children: [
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
          ],
        ),
        SizedBox(height: wide ? 12 : 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ToneLink(
            label: 'Dry run first',
            color: ToneRole.device.accent(Theme.of(context).brightness),
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            onTap: canManageSnapshots ? () => _applyPolicy(dryRun: true) : null,
          ),
        ),
        ToneButton(
          label: 'Apply policy',
          expand: true,
          height: wide ? 48 : 50,
          loading: _busy,
          onPressed: canManageSnapshots
              ? () => _applyPolicy(dryRun: false)
              : null,
        ),
      ],
    );

    return QuietPage(
      maxWidth: wide ? 1200 : 760,
      vertical: 40,
      scrollable: false,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TonePushedActionHeader(
              title: 'Manage versions',
              subtitle:
                  '$versionCount $versionLabel · ${widget.repository.name}',
              onBack: () => Navigator.of(context).maybePop(),
              wideEdgeOutset: 80,
              wideSubtitleGap: 4,
              action: _selectedIds.isNotEmpty
                  ? ToneLink(
                      label: 'Delete ${_selectedIds.length}',
                      color: ToneRole.rose.accent(Theme.of(context).brightness),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                      onTap: _busy ? null : _forgetSelected,
                    )
                  : null,
            ),
            SizedBox(height: wide ? 28 : 20),
            if (!canManageSnapshots) ...[
              ToneBanner(
                role: ToneRole.amber,
                title: _manageSnapshotsReason,
                icon: 'triangle-alert',
              ),
              const SizedBox(height: 20),
            ],
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: versionsSection),
                  const SizedBox(width: 40),
                  SizedBox(
                    width: 400,
                    child: deletedAny
                        ? _ManageSidebar(
                            repository: widget.repository,
                            versionCount: _versions.length,
                            showSettings: false,
                          )
                        : retentionSection,
                  ),
                ],
              )
            else ...[
              versionsSection,
              if (!deletedAny) ...[
                const SizedBox(height: 16),
                retentionSection,
              ],
            ],
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  String _formatSnapshotDate(DateTime time) {
    final t = time.toLocal();
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}

class _ManageSidebar extends StatelessWidget {
  const _ManageSidebar({
    required this.repository,
    required this.versionCount,
    this.showSettings = true,
  });

  final RepositoryConfig repository;
  final int versionCount;
  final bool showSettings;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidebarActivitySection(repository: repository, limit: 2),
        const SizedBox(height: 24),
        ToneSidebarSection(
          title: 'Backup',
          child: SidebarBackupContextCard(
            repository: repository,
            versionCount: versionCount,
          ),
        ),
        if (showSettings) ...[
          const SizedBox(height: 24),
          SidebarBackupSettingsSection(repository: repository),
        ],
      ],
    );
  }
}

class _ManageVersionRow extends StatelessWidget {
  final SnapshotSummary version;
  final String dateLabel;
  final bool selected;
  final bool enabled;
  final ValueChanged<bool?> onSelected;
  final VoidCallback onRewrite;

  const _ManageVersionRow({
    required this.version,
    required this.dateLabel,
    required this.selected,
    required this.enabled,
    required this.onSelected,
    required this.onRewrite,
  });

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return InkWell(
      onTap: enabled ? () => onSelected(!selected) : null,
      excludeFromSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              // The version is one control for a screen reader, the Rewrite
              // button beside it another.
              Expanded(
                child: Semantics(
                  container: true,
                  button: true,
                  checked: selected,
                  enabled: enabled,
                  label:
                      '${formatVersionTime(context, version.time)}, $dateLabel',
                  onTap: enabled ? () => onSelected(!selected) : null,
                  excludeSemantics: true,
                  child: Row(
                    children: [
                      ExcludeFocus(
                        child: ToneCheckbox(
                          value: selected,
                          onChanged: enabled
                              ? (value) => onSelected(value)
                              : null,
                          semanticLabel: formatVersionTime(
                            context,
                            version.time,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              formatVersionTime(context, version.time),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.codeTextStyle(
                                TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: mono.ink,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              dateLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.toneBody.copyWith(fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ToneIconButton(
                icon: 'pencil',
                tooltip: 'Rewrite (exclude paths)',
                onPressed: enabled ? onRewrite : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExcludePathsSheet extends StatefulWidget {
  const _ExcludePathsSheet();

  @override
  State<_ExcludePathsSheet> createState() => _ExcludePathsSheetState();
}

class _ExcludePathsSheetState extends State<_ExcludePathsSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          maxLines: 4,
          autofocus: true,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            height: 20 / 15,
            color: context.mono.ink,
          ),
          decoration: toneInputDecoration(
            context,
            hintText: 'One path per line, e.g.:\n/home/user/.cache\n/tmp',
          ),
        ),
        const SizedBox(height: 24),
        ToneButton(
          label: 'Rewrite',
          expand: true,
          onPressed: () {
            final lines = _controller.text
                .split('\n')
                .map((l) => l.trim())
                .where((l) => l.isNotEmpty)
                .toList();
            Navigator.of(context).pop(lines);
          },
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
    final mono = context.mono;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 42),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 15,
                  height: 20 / 15,
                  fontWeight: FontWeight.w500,
                  color: mono.ink,
                ),
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 72,
              child: Semantics(
                label: label,
                child: TextFormField(
                  initialValue: value == 0 ? '' : value.toString(),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    height: 20 / 13,
                    color: mono.muted,
                  ),
                  decoration: InputDecoration(
                    hintText: '0',
                    isDense: true,
                    hintStyle: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      color: mono.faint,
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 0,
                      vertical: 6,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (text) {
                    final n = int.tryParse(text) ?? 0;
                    onChanged(n);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
