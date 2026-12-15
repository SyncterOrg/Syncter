import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/cancellable_progress.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/surface_card.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_checkbox.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sharing/presentation/rclone_share_screen.dart';
import '../../sharing/presentation/share_file_screen.dart';
import '../../sharing/presentation/shares_screen.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/presentation/sync_policy_screen.dart';
import '../../sync/presentation/sync_settings_screen.dart';
import '../application/pending_repository_removal_provider.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';

const _desktopSections = <String>[
  'General',
  'Sharing and sync',
  'Maintenance',
  'Danger zone',
];

class RepositorySettingsScreen extends ConsumerStatefulWidget {
  final RepositoryConfig repository;

  const RepositorySettingsScreen({super.key, required this.repository});

  @override
  ConsumerState<RepositorySettingsScreen> createState() =>
      _RepositorySettingsScreenState();
}

class _RepositorySettingsScreenState
    extends ConsumerState<RepositorySettingsScreen> {
  late RepositoryConfig _repository;
  late Future<String> _globalCompressionFuture;

  bool _isCheckingHealth = false;
  bool _checkingDeep = false;
  String? _healthResult;

  bool _isPruning = false;

  /// The repository running a health check or cleanup, to cancel it.
  FFIRepository? _maintenanceFfi;
  String? _pruneResult;

  bool _isRepairingVersions = false;
  FFIRepository? _repairFfi;

  bool _isRepairingIndex = false;
  FFIRepository? _repairIndexFfi;
  bool _repairIndexReadAll = false;

  bool _isUnlocking = false;

  bool _isUpgrading = false;
  int _upgradeTotal = 0;
  int _upgradeMoved = 0;
  bool _upgradeCancelling = false;
  Timer? _upgradePoll;
  bool _upgradePolling = false;
  Future<void> Function()? _upgradeCancel;

  bool _isCopying = false;
  Map<String, dynamic> _copyStats = const {};
  Timer? _copyPoll;
  bool _copyPolling = false;
  Future<void> Function()? _cancelCopyAction;

  String? _webDavUrl;
  String? _webDavResult;
  FFIRepository? _webDavFfi;

  int _sectionIndex = 0;

  List<RepositoryKeyInfo> _keys = const [];
  bool _keysLoading = true;
  String? _keysError;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository;
    _globalCompressionFuture = ref
        .read(backupDefaultsServiceProvider)
        .getGlobalCompression();
    _loadKeys();
  }

  @override
  void dispose() {
    _upgradePoll?.cancel();
    _copyPoll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repository = _repository;
    final isLocal = repository.type == 'local';
    final operations = RepositoryCapabilities.operationsFor(repository);
    final availability = operations.availability;
    final subtitle =
        '${isLocal ? 'This device' : 'Cloud storage'} '
        '· ${repository.path}';
    final queries = MediaQuery.sizeOf(context);
    final wide = queries.width >= toneSheetBreakpoint;

    return QuietPage(
      maxWidth: wide ? 1200 : 560,
      vertical: wide ? 84 : 56,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final desktop = constraints.maxWidth >= toneSheetBreakpoint;
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(context, desktop: desktop, subtitle: subtitle),
              SizedBox(height: desktop ? 29 : 40),
              if (!desktop && !availability.isAvailable) ...[
                _HairlineNotice(
                  message:
                      availability.reason ??
                      'This backup is unavailable in the current app variant.',
                ),
                const SizedBox(height: 24),
              ],
              if (desktop)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 300, child: _buildSectionNav(context)),
                    const SizedBox(width: 40),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!availability.isAvailable) ...[
                            _HairlineNotice(
                              message:
                                  availability.reason ??
                                  'This backup is unavailable in the current '
                                      'app variant.',
                            ),
                            const SizedBox(height: 24),
                          ],
                          _buildSelectedSection(desktop: true),
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                _generalSection(desktop: false),
                const SizedBox(height: 32),
                _sharingSyncSection(),
                const SizedBox(height: 32),
                _maintenanceSection(),
                const SizedBox(height: 32),
                _dangerSection(),
                const SizedBox(height: 48),
              ],
            ],
          );
          return body;
        },
      ),
    );
  }

  Widget _header(
    BuildContext context, {
    required bool desktop,
    required String subtitle,
  }) {
    void onBack() => Navigator.of(context).maybePop();
    if (!desktop) {
      return TonePushedHeader(
        title: _repository.name,
        subtitle: subtitle,
        onBack: onBack,
      );
    }
    final mono = context.mono;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(_repository.name, style: context.toneTabTitle),
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13,
                  height: 17 / 13,
                  color: mono.muted,
                ),
              ),
            ],
          ),
        ),
        QuietBackRow(onBack: onBack),
      ],
    );
  }

  Widget _buildSectionNav(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ToneSectionHeader('Sections'),
        const SizedBox(height: 8),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _desktopSections.length; i++) ...[
                if (i > 0) _InsetHairline(color: mono.line, inset: 16),
                _SectionNavRow(
                  title: _desktopSections[i],
                  selected: _sectionIndex == i,
                  onTap: () => setState(() => _sectionIndex = i),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSelectedSection({required bool desktop}) {
    switch (_sectionIndex) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _generalSection(desktop: desktop),
            const SizedBox(height: 32),
          ],
        );
      case 1:
        return _sharingSyncSection();
      case 2:
        return _maintenanceSection();
      default:
        if (!desktop) return _dangerSection();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ToneGroupCard(children: _maintenanceRows().skip(1).toList()),
            const SizedBox(height: 32),
            _dangerSection(),
          ],
        );
    }
  }

  // -------------------------------------------------------------------------
  // Sections
  // -------------------------------------------------------------------------

  Widget _generalSection({required bool desktop}) {
    final availability = RepositoryCapabilities.operationsFor(_repository)
        .availability;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ToneSectionHeader('Backup'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneListRow(title: 'Rename', onTap: _showRenameDialog),
            ToneListRow(
              title: 'Password',
              subtitle: 'Update the saved password for this backup.',
              onTap: _showPasswordDialog,
            ),
            ToneListRow(
              title: 'Use this backup',
              subtitle: availability.isAvailable
                  ? 'Make this the active backup.'
                  : 'Unavailable in this app variant.',
              onTap: availability.isAvailable
                  ? () => _activateRepository(context)
                  : null,
            ),
            FutureBuilder<String>(
              future: _globalCompressionFuture,
              builder: (context, snapshot) {
                final globalCompression = normalizeBackupCompression(
                  snapshot.data,
                );
                final repoCompression = _repository.defaultCompression.trim();
                final effectiveCompression = repoCompression.isEmpty
                    ? globalCompression
                    : normalizeBackupCompression(repoCompression);
                return ToneListRow(
                  title: 'Default backup compression',
                  subtitle: repoCompression.isEmpty
                      ? 'Inheriting global default: '
                            '${backupCompressionLabel(effectiveCompression)}'
                      : 'Backup default: '
                            '${backupCompressionLabel(effectiveCompression)}',
                  onTap: () => _showCompressionSheet(globalCompression),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 32),
        const ToneSectionHeader('Keys'),
        const SizedBox(height: 8),
        _buildKeysSection(desktop: desktop),
      ],
    );
  }

  Widget _sharingSyncSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ToneSectionHeader('Sharing'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Shared with me / my shares',
              subtitle: 'Open link shares or download account shares.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SharesScreen()),
              ),
            ),
            ToneListRow(
              title: 'Create rclone public link',
              subtitle:
                  'Upload an encrypted file and use the backend public link.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const RcloneShareScreen(),
                ),
              ),
            ),
            ToneListRow(
              title: 'Share a file',
              subtitle: 'Encrypt a file and upload it to the share relay.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const ShareFileScreen(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        const ToneSectionHeader('Copy'),
        const SizedBox(height: 8),
        ToneGroupCard(children: [_copyRow()]),
        const SizedBox(height: 32),
        const ToneSectionHeader('Sync'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Sync rules',
              subtitle:
                  'Choose what syncs, when it runs, and how conflicts resolve.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      SyncPolicyScreen(repositoryId: _repository.id),
                ),
              ),
            ),
            ToneListRow(
              title: 'Sync activity',
              subtitle: 'Review recent sync jobs from this device.',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SyncSettingsScreen(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _copyRow() {
    if (_isCopying) {
      final snapshots = (_copyStats['snapshots'] as num?)?.toInt() ?? 0;
      final dataBlobs = (_copyStats['data_blobs'] as num?)?.toInt() ?? 0;
      final packsTotal = (_copyStats['packs_total'] as num?)?.toInt() ?? 0;
      final packsCopied = (_copyStats['packs_copied'] as num?)?.toInt() ?? 0;
      final fraction = packsTotal > 0
          ? (packsCopied / packsTotal).clamp(0.0, 1.0).toDouble()
          : null;
      return ToneListRow(
        title: 'Copy versions to another backup',
        subtitle: '$snapshots versions · $dataBlobs data blocks',
        progress: fraction,
        progressRole: ToneRole.cloud,
        value: 'Cancel',
        valueSemanticsLabel: 'Cancel copy',
        onValueTap: () => _cancelCopyAction?.call(),
      );
    }
    return ToneListRow(
      title: 'Copy versions to another backup',
      subtitle: 'Replicate every version into a second backup.',
      onTap: _copySnapshots,
    );
  }

  Widget _maintenanceSection() {
    final rows = _maintenanceRows();
    if (_webDavUrl != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ToneSectionHeader('Maintenance'),
          const SizedBox(height: 8),
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DavExpandedBlock(
                  url: _webDavUrl!,
                  onOpen: _openWebDav,
                  onStop: _stopWebDav,
                ),
                for (final row in rows) ...[
                  _InsetHairline(color: context.mono.line, inset: 16),
                  row,
                ],
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ToneSectionHeader('Maintenance'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Browse versions over WebDAV',
              subtitle:
                  _webDavResult ??
                  'Serve versions read-only on localhost for Finder, '
                      'Explorer, or a video player.',
              onTap: _startWebDav,
            ),
            ...rows,
          ],
        ),
      ],
    );
  }

  List<Widget> _maintenanceRows() {
    final availability = RepositoryCapabilities.operationsFor(_repository)
        .availability;
    final pruneSupport = RepositoryCapabilities.operationsFor(_repository)
        .prune;
    final rows = <Widget>[];

    if (_isRepairingVersions) {
      rows.add(
        ToneListRow(
          title: 'Repair damaged versions',
          subtitle: 'Repairing versions',
          progressIndeterminate: true,
          progressRole: ToneRole.teal,
          value: 'Cancel',
          valueSemanticsLabel: 'Cancel version repair',
          onValueTap: () => _repairFfi?.cancelOperation(EngineOperation.repair),
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Repair damaged versions',
          subtitle: 'Remove missing stored data and unreadable directories.',
          onTap: _repairSnapshots,
        ),
      );
    }

    if (_isRepairingIndex) {
      rows.add(
        ToneListRow(
          title: 'Repair index',
          subtitle: 'Rebuilding the index…',
          progressIndeterminate: true,
          value: 'Cancel',
          valueSemanticsLabel: 'Cancel index repair',
          onValueTap: () =>
              _repairIndexFfi?.cancelOperation(EngineOperation.repair),
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Repair index',
          subtitle: 'Rebuild the index when it is missing or damaged.',
          onTap: _repairIndex,
        ),
      );
      rows.add(
        ToneToggleRow(
          title: 'Read all data',
          subtitle: 'Slower. Repair index also reads every stored file.',
          value: _repairIndexReadAll,
          onChanged: (value) => setState(() => _repairIndexReadAll = value),
        ),
      );
    }

    if (_isUnlocking) {
      rows.add(
        const ToneListRow(
          title: 'Unlock backup',
          subtitle: 'Removing locks…',
          progressIndeterminate: true,
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Unlock backup',
          subtitle:
              'Remove leftover locks from interrupted runs, or forcefully '
              'remove all locks.',
          onTap: _unlockRepository,
        ),
      );
    }

    if (_isUpgrading) {
      final double? fraction = _upgradeTotal > 0
          ? (_upgradeMoved / _upgradeTotal).clamp(0.0, 1.0).toDouble()
          : null;
      rows.add(
        ToneListRow(
          title: 'Upgrade backup format',
          subtitle: _upgradeTotal > 0
              ? '$_upgradeMoved of $_upgradeTotal files moved'
              : 'Preparing…',
          progress: fraction,
          value: _upgradeCancelling ? 'Cancelling…' : 'Cancel',
          valueSemanticsLabel: 'Cancel upgrade',
          onValueTap: _upgradeCancelling ? null : _cancelUpgrade,
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Upgrade backup format',
          subtitle:
              'Use the standard restic format so the restic command-line '
              'tool can open this backup.',
          onTap: _upgradeRepositoryLayout,
        ),
      );
    }

    final checkingHealth = _isCheckingHealth && !_checkingDeep;
    final healthSubtitle = checkingHealth
        ? 'Checking…'
        : (_healthResult == null
              ? 'Verify this backup.'
              : 'Status: $_healthResult');
    rows.add(
      ToneListRow(
        title: 'Health check',
        subtitle: healthSubtitle,
        progressIndeterminate: checkingHealth,
        value: checkingHealth ? 'Cancel' : 'Check',
        valueSemanticsLabel: checkingHealth
            ? 'Cancel health check'
            : 'Run backup health check',
        onValueTap: checkingHealth
            ? () => _maintenanceFfi?.cancelOperation(EngineOperation.check)
            : (availability.isAvailable && !_isCheckingHealth
                  ? () => _runHealthCheck()
                  : null),
      ),
    );

    if (_isCheckingHealth && _checkingDeep) {
      rows.add(
        ToneListRow(
          title: 'Deep health check',
          subtitle: 'Read all stored data. This can take a long time.',
          progressIndeterminate: true,
          value: 'Cancel',
          valueSemanticsLabel: 'Cancel deep health check',
          onValueTap: () =>
              _maintenanceFfi?.cancelOperation(EngineOperation.check),
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Deep health check',
          subtitle: 'Read all stored data. This can take a long time.',
          value: _isCheckingHealth ? null : 'Deep check',
          valueSemanticsLabel: 'Read all backup data',
          onValueTap: (!_isCheckingHealth && availability.isAvailable)
              ? () => _runHealthCheck(readData: true)
              : null,
        ),
      );
    }

    if (_isPruning) {
      rows.add(
        ToneListRow(
          title: 'Clean up old versions',
          subtitle: 'Cleaning up…',
          progressIndeterminate: true,
          value: 'Cancel',
          valueSemanticsLabel: 'Cancel cleanup',
          onValueTap: () =>
              _maintenanceFfi?.cancelOperation(EngineOperation.prune),
        ),
      );
    } else {
      rows.add(
        ToneListRow(
          title: 'Clean up old versions',
          subtitle: _pruneResult ?? 'Reclaim unused space.',
          value: 'Clean up',
          valueSemanticsLabel: 'Clean up old versions',
          onValueTap: pruneSupport.isAvailable ? _showPruneSheet : null,
        ),
      );
    }

    return rows;
  }

  Widget _dangerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ToneSectionHeader('Danger zone'),
        const SizedBox(height: 8),
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Remove this backup',
              danger: true,
              minHeight: 56,
              trailingChevron: false,
              onTap: () => _confirmDeleteRepo(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKeysSection({required bool desktop}) {
    if (_keysLoading) {
      if (desktop) {
        return SurfaceCard(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
          child: const ToneProgressBar(
            indeterminate: true,
            role: ToneRole.device,
            height: 4,
          ),
        );
      }
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: ToneProgressBar(
          indeterminate: true,
          role: ToneRole.device,
          height: 4,
        ),
      );
    }
    if (_keysError != null) {
      final ink = context.mono.ink;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _keysError!,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13.5,
              height: 20 / 13.5,
              color: ink,
            ),
          ),
          const SizedBox(height: 4),
          ToneLink(
            label: 'Retry',
            onTap: _loadKeys,
            color: ink,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            padding: const EdgeInsets.symmetric(vertical: 4),
          ),
        ],
      );
    }
    return ToneGroupCard(
      children: [
        for (final key in _keys)
          ToneListRow(
            title: key.current ? '${key.shortId} · current' : key.shortId,
            subtitle:
                '${key.username.isEmpty ? 'user' : key.username}'
                '${key.hostname.isEmpty ? '' : '@${key.hostname}'}',
            value: key.current ? null : 'Remove',
            valueSemanticsLabel: 'Remove key ${key.shortId}',
            onValueTap: key.current ? null : () => _removeKey(key),
          ),
        ToneListRow(
          title: 'Add password key',
          subtitle: 'Add another password that can unlock this backup.',
          onTap: _addKey,
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Actions
  // -------------------------------------------------------------------------

  Future<void> _activateRepository(BuildContext context) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(_repository.id);
    if (!context.mounted) return;
    showToneToast(
      context,
      message: '${_repository.name} is now active.',
      type: ToneToastType.success,
    );
  }

  Future<void> _showRenameDialog() async {
    final name = await showToneSheet<String>(
      context,
      title: 'Rename',
      builder: (_) => _RenameSheet(initialName: _repository.name),
    );
    if (!mounted || name == null || name == _repository.name) return;

    final updated = _repository.copyWith(name: name);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
  }

  Future<void> _showPasswordDialog() async {
    final password = await showToneSheet<String>(
      context,
      title: 'Backup password',
      subtitle:
          'The saved password unlocks this backup location. Changing it does '
          'not re-encrypt existing backups, so it must match the backup\'s '
          'password.',
      builder: (_) => const _PasswordSheet(),
    );
    if (!mounted || password == null || password == _repository.password) {
      return;
    }

    final updated = _repository.copyWith(password: password);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
    showToneToast(
      context,
      message: 'Backup password updated',
      type: ToneToastType.success,
    );
  }

  Future<void> _runHealthCheck({bool readData = false}) async {
    final availability = RepositoryCapabilities.operationsFor(_repository)
        .availability;
    if (!availability.isAvailable) {
      setState(() {
        _healthResult = availability.reason;
      });
      return;
    }

    setState(() {
      _isCheckingHealth = true;
      _checkingDeep = readData;
      _healthResult = null;
    });

    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      _maintenanceFfi = session.ffiRepository;

      final result = await session.ffiRepository.check(
        session.repository.password,
        readData: readData,
      );
      final healthy = result['healthy'] ?? result['data']?['healthy'] ?? false;
      if (!mounted) return;
      setState(() {
        _isCheckingHealth = false;
        _checkingDeep = false;
        _healthResult = healthy ? 'healthy' : 'issues found';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] health check failed: $error');
      if (!mounted) return;
      setState(() {
        _isCheckingHealth = false;
        _checkingDeep = false;
        _healthResult = uiErrorMessage(
          error,
          fallback: 'The health check could not finish. Please try again.',
        );
      });
    }
  }

  Future<void> _startWebDav() async {
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final result = await session.ffiRepository.startWebDav(
        session.repository.password,
      );
      final baseUrl = (result['url'] ?? '').toString();
      final token = (result['token'] ?? '').toString();
      if (baseUrl.isEmpty || token.isEmpty) {
        throw const FormatException('WebDAV server returned no URL.');
      }
      final authenticated = '$baseUrl?token=${Uri.encodeQueryComponent(token)}';
      if (!mounted) return;
      setState(() {
        _webDavUrl = authenticated;
        _webDavResult = null;
        _webDavFfi = session.ffiRepository;
      });
    } on Object catch (error) {
      if (!mounted) return;
      const fallback = 'Could not start WebDAV';
      final message = uiErrorMessage(error, fallback: fallback);
      showToneToast(
        context,
        message: message,
        sub: message == fallback ? 'Try again, or restart Syncter.' : null,
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    }
  }

  Future<void> _openWebDav() async {
    final url = _webDavUrl;
    if (url == null) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _stopWebDav() async {
    final ffi = _webDavFfi;
    if (ffi == null) return;
    try {
      await ffi.stopWebDav();
    } on Object catch (error) {
      debugPrint('[RepositorySettings] stop WebDAV failed: $error');
      return;
    }
    if (!mounted) return;
    setState(() {
      _webDavUrl = null;
      _webDavFfi = null;
      _webDavResult = 'Server stopped.';
    });
  }

  Future<void> _repairSnapshots() async {
    final settings = await showToneSheet<_RepairSnapshotsSettings>(
      context,
      title: 'Repair damaged versions',
      subtitle:
          'Creates replacement versions with missing stored data and '
          'unreadable directories removed. This can cause data loss. Copy '
          'the backup first and run a dry run.',
      builder: (_) => const _RepairSnapshotsSheet(),
    );
    if (settings == null || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      if (!mounted) return;
      final ffi = session.ffiRepository;
      _repairFfi = ffi;
      setState(() => _isRepairingVersions = true);
      final result = await showCancellableProgress<Map<String, dynamic>>(
        context,
        title: 'Repairing versions',
        task: ffi.repairSnapshots(
          password: session.repository.password,
          dryRun: settings.dryRun,
          forget: settings.forget,
          confirm: settings.forget,
        ),
        onCancel: () => ffi.cancelOperation(EngineOperation.repair),
      );
      final results = result['results'];
      final count = results is List ? results.length : 0;
      if (!mounted) return;
      showToneToast(
        context,
        message: settings.dryRun
            ? 'Would inspect $count version(s).'
            : 'Repaired $count version(s).',
        type: settings.dryRun ? ToneToastType.info : ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'Version repair failed.'),
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    } finally {
      _repairFfi = null;
      if (mounted) setState(() => _isRepairingVersions = false);
    }
  }

  Future<void> _repairIndex() async {
    setState(() => _isRepairingIndex = true);
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final ffi = session.ffiRepository;
      _repairIndexFfi = ffi;
      await ffi.repairIndex(
        session.repository.password,
        readAllPacks: _repairIndexReadAll,
        confirm: true,
      );
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Backup index repaired.',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'Index repair failed.'),
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    } finally {
      _repairIndexFfi = null;
      if (mounted) setState(() => _isRepairingIndex = false);
    }
  }

  Future<void> _unlockRepository() async {
    final settings = await showToneSheet<_UnlockSettings>(
      context,
      title: 'Unlock backup',
      subtitle:
          'Interrupted runs leave leftover locks behind. Removing all locks '
          'can interrupt another device that is still working.',
      builder: (_) => const _UnlockSheet(),
    );
    if (settings == null || !mounted) return;
    setState(() => _isUnlocking = true);
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      _maintenanceFfi = session.ffiRepository;
      final removed = await session.ffiRepository.unlockRepository(
        session.repository.password,
        removeAll: settings.removeAll,
        confirm: settings.removeAll && settings.confirm,
      );
      if (!mounted) return;
      showToneToast(
        context,
        message: removed == 0
            ? 'No locks removed.'
            : 'Removed $removed lock${removed == 1 ? '' : 's'}.',
        type: removed == 0 ? ToneToastType.info : ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'Unlock failed.'),
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    } finally {
      if (mounted) setState(() => _isUnlocking = false);
    }
  }

  Future<void> _upgradeRepositoryLayout() async {
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final status = await session.ffiRepository.repositoryLayout();
      if (!mounted) return;
      if (status['upgrade_available'] != true) {
        showToneToast(
          context,
          message: 'This backup already uses the standard format.',
          type: ToneToastType.info,
        );
        return;
      }
      final confirmed = await showToneSheet<bool>(
        context,
        title: 'Upgrade backup format?',
        subtitle:
            'Files are moved into the standard restic layout, so the restic '
            'command-line tool can open this backup. Nothing is re-uploaded '
            'where the storage provider supports moves.',
        builder: (_) => const _UpgradeSheet(),
      );
      if (confirmed != true || !mounted) return;
      final ffi = session.ffiRepository;
      setState(() {
        _isUpgrading = true;
        _upgradeTotal = 0;
        _upgradeMoved = 0;
        _upgradeCancelling = false;
      });
      _upgradeCancel = () => ffi.cancelOperation(EngineOperation.layout);
      _upgradePoll?.cancel();
      _upgradePoll = Timer.periodic(
        const Duration(milliseconds: 500),
        (_) => _pollUpgradeProgress(ffi),
      );
      final result = await showCancellableProgress<Map<String, dynamic>>(
        context,
        title: 'Upgrading backup format',
        task: ffi.upgradeRepositoryLayout(session.repository.password),
        onCancel: () => ffi.cancelOperation(EngineOperation.layout),
      );
      if (!mounted) return;
      final moved = (result['moved'] as num?)?.toInt() ?? 0;
      showToneToast(
        context,
        message: 'Backup upgraded to the standard format ($moved files moved).',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'Upgrade failed.'),
        sub: 'The backup stays readable. Run the upgrade again.',
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    } finally {
      _upgradePoll?.cancel();
      _upgradePoll = null;
      _upgradeCancel = null;
      if (mounted) {
        setState(() {
          _isUpgrading = false;
          _upgradeCancelling = false;
        });
      }
    }
  }

  Future<void> _pollUpgradeProgress(FFIRepository ffi) async {
    if (_upgradePolling) return;
    _upgradePolling = true;
    try {
      final progress = await ffi.upgradeRepositoryLayoutProgress();
      if (!mounted) return;
      setState(() {
        _upgradeTotal = (progress['total'] as num?)?.toInt() ?? _upgradeTotal;
        _upgradeMoved = (progress['moved'] as num?)?.toInt() ?? _upgradeMoved;
      });
    } on Object {
      // Best effort; the upgrade future reports real errors.
    } finally {
      _upgradePolling = false;
    }
  }

  void _cancelUpgrade() {
    if (_upgradeCancelling) return;
    setState(() => _upgradeCancelling = true);
    final cancel = _upgradeCancel;
    if (cancel != null) unawaited(cancel());
  }

  Future<void> _copySnapshots() async {
    List<Connection> connections;
    try {
      connections = await ref
          .read(connectionServiceProvider)
          .getAllConnections();
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Could not load connections. Try again.',
        ),
        type: ToneToastType.error,
      );
      return;
    }
    if (!mounted) return;
    final settings = await showToneSheet<_CopySnapshotsSettings>(
      context,
      title: 'Copy versions',
      subtitle:
          'Copy versions from ${_repository.name} into another backup. '
          'Existing copies are skipped.',
      builder: (_) => _CopySnapshotsSheet(connections: connections),
    );
    if (settings == null || !mounted) return;
    final connection = connections
        .where((entry) => entry.id == settings.connectionId)
        .firstOrNull;
    if (connection == null) return;
    if (connection.rcloneConfig.trim().isEmpty) {
      showToneToast(
        context,
        message: 'This connection has no rclone config.',
        type: ToneToastType.warning,
      );
      return;
    }
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final decoded = jsonDecode(connection.rcloneConfig);
      if (decoded is! Map) {
        throw const FormatException('Invalid rclone config.');
      }
      final config = <String, String>{};
      decoded.forEach((key, value) {
        config[key.toString()] = value.toString();
      });
      await session.ffiRepository.registerRemote(connection.id, config);
      if (!mounted) return;
      final ffi = session.ffiRepository;
      setState(() {
        _isCopying = true;
        _copyStats = const {};
        _cancelCopyAction = ffi.cancelCopy;
      });
      final copyFuture = ffi.copySnapshots(
        SnapshotCopyRequest(
          sourceRemote: _repository.type == 'local'
              ? ''
              : _repository.remoteName,
          sourcePath: _repository.path,
          sourcePassword: _repository.password,
          destinationRemote: connection.id,
          destinationPath: settings.path,
          destinationPassword: settings.password,
          host: settings.host,
          tags: settings.tags,
        ),
      );
      _copyPoll?.cancel();
      _copyPoll = Timer.periodic(
        const Duration(milliseconds: 600),
        (_) => _pollCopyProgress(ffi),
      );
      final result = await showCancellableProgress<Map<String, dynamic>>(
        context,
        title: 'Copying versions',
        task: copyFuture,
        onCancel: ffi.cancelCopy,
      );
      if (!mounted) return;
      final copied = (result['copied'] as List?)?.length ?? 0;
      final skipped = (result['skipped'] as List?)?.length ?? 0;
      showToneToast(
        context,
        message: 'Copied $copied version(s); skipped $skipped.',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(error, fallback: 'Version copy failed.'),
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    } finally {
      _copyPoll?.cancel();
      _copyPoll = null;
      if (mounted) {
        setState(() {
          _isCopying = false;
          _cancelCopyAction = null;
        });
      }
    }
  }

  Future<void> _pollCopyProgress(FFIRepository ffi) async {
    if (_copyPolling) return;
    _copyPolling = true;
    try {
      final progress = await ffi.copyProgress();
      final stats = progress['stats'];
      if (mounted && stats is Map) {
        setState(() => _copyStats = Map<String, dynamic>.from(stats));
      }
    } on Object {
      // Progress polling is best-effort; the copy future reports real errors.
    } finally {
      _copyPolling = false;
    }
  }

  Future<void> _loadKeys() async {
    if (mounted) {
      setState(() {
        _keysLoading = true;
        _keysError = null;
      });
    }
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final keys = await session.ffiRepository.listKeys(
        session.repository.password,
      );
      if (!mounted) return;
      setState(() {
        _keys = keys;
        _keysLoading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _keysLoading = false;
        _keysError = uiErrorMessage(
          error,
          fallback: 'Backup keys could not be loaded.',
        );
      });
    }
  }

  Future<void> _addKey() async {
    final value = await showToneSheet<_NewKey>(
      context,
      title: 'Add backup key',
      builder: (_) => const _AddKeySheet(),
    );
    if (value == null || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final id = await session.ffiRepository.addKey(
        password: session.repository.password,
        newPassword: value.password,
        username: value.username,
        hostname: value.hostname,
      );
      await _loadKeys();
      if (!mounted) return;
      showToneToast(
        context,
        message: 'Added backup key ${id.substring(0, 8)}.',
        type: ToneToastType.success,
      );
    } on Object catch (error) {
      if (!mounted) return;
      showToneToast(
        context,
        message: uiErrorMessage(
          error,
          fallback: 'Could not add the key. Check it and try again.',
        ),
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _removeKey(RepositoryKeyInfo key) async {
    final index = _keys.indexOf(key);
    if (index < 0) return;
    setState(() => _keys = [..._keys]..removeAt(index));
    final container = ProviderScope.containerOf(context, listen: false);
    final account =
        '${key.username.isEmpty ? 'user' : key.username}'
        '${key.hostname.isEmpty ? '' : '@${key.hostname}'}';
    unawaited(
      showUndoToast(
        context,
        message: 'Backup key removed',
        sub: '${key.shortId} · $account',
        duration: const Duration(seconds: 5),
        icon: 'trash',
        onCommit: () => unawaited(_commitRemoveKey(container, key, index)),
        onUndo: () {
          if (!mounted) return;
          if (_keys.any((entry) => entry.id == key.id)) return;
          setState(() {
            final next = [..._keys];
            next.insert(index.clamp(0, next.length), key);
            _keys = next;
          });
        },
      ),
    );
  }

  Future<void> _commitRemoveKey(
    ProviderContainer container,
    RepositoryKeyInfo key,
    int index,
  ) async {
    try {
      final session = await container
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      await session.ffiRepository.removeKey(
        password: session.repository.password,
        id: key.id,
      );
      if (!mounted) return;
      await _loadKeys();
    } on Object {
      if (!mounted) return;
      if (!_keys.any((entry) => entry.id == key.id)) {
        setState(() {
          final next = [..._keys];
          next.insert(index.clamp(0, next.length), key);
          _keys = next;
        });
      }
      showToneToast(
        context,
        message: 'Could not remove the key',
        sub: 'Try again.',
        type: ToneToastType.error,
        icon: 'triangle-alert',
      );
    }
  }

  Future<void> _showCompressionSheet(String globalCompression) async {
    final selected = await showToneSheet<String>(
      context,
      title: 'Backup Compression Default',
      builder: (_) => _CompressionSheet(
        initial: _repository.defaultCompression.trim(),
        globalCompression: globalCompression,
      ),
    );
    if (!mounted || selected == null) return;
    final updated = _repository.copyWith(defaultCompression: selected);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
  }

  Future<void> _showPruneSheet() async {
    final settings = await showToneSheet<_PruneSettings>(
      context,
      title: 'Clean Up Backup',
      subtitle:
          'Removes unused data and reorganises stored data to free space. '
          'This does not remove versions.',
      builder: (_) => const _PruneSheet(),
    );
    if (settings == null || !mounted) return;
    await _runPrune(settings);
  }

  Future<void> _runPrune(_PruneSettings settings) async {
    final pruneSupport = RepositoryCapabilities.operationsFor(_repository)
        .prune;
    if (!pruneSupport.isAvailable) {
      setState(() {
        _pruneResult =
            pruneSupport.unavailableReason ??
            RepositoryCapabilities.unsupportedMutationReason;
      });
      return;
    }

    setState(() {
      _isPruning = true;
      _pruneResult = null;
    });

    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      _maintenanceFfi = session.ffiRepository;

      await session.ffiRepository.prune(
        session.repository.password,
        settings.unusedPercent.toStringAsFixed(0),
        dryRun: settings.dryRun,
        repackCacheableOnly: settings.repackCacheableOnly,
        repackUncompressed: settings.repackUncompressed,
      );
      await ref
          .read(repositoryMetadataStoreProvider)
          .removeRepositoryStats(session.repository.id);
      ref.invalidate(repositoryStatsProvider(session.repository));
      if (!mounted) return;
      setState(() {
        _isPruning = false;
        _pruneResult = settings.dryRun
            ? 'Cleanup preview complete. No data was removed.'
            : 'Cleanup completed successfully';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] prune failed: $error');
      if (!mounted) return;
      setState(() {
        _isPruning = false;
        _pruneResult = isCancelledError(error)
            ? 'Cleanup cancelled. Unused data stays until the next cleanup.'
            : uiErrorMessage(
                error,
                fallback: 'Could not finish the cleanup. Please try again.',
              );
      });
    }
  }

  void _confirmDeleteRepo(BuildContext context) {
    final repository = _repository;
    final container = ProviderScope.containerOf(context, listen: false);
    final pendingRemoval = container.read(
      pendingRepositoryRemovalProvider.notifier,
    );
    pendingRemoval.markPending(repository.id);
    unawaited(
      showUndoToast(
        context,
        message: 'Backup removed',
        sub: '${repository.name} · ${repository.path}',
        duration: const Duration(seconds: 5),
        icon: 'trash',
        onCommit: () => unawaited(
          _commitDeleteRepository(container, repository, pendingRemoval),
        ),
        onUndo: () => pendingRemoval.clear(repository.id),
      ),
    );
    // Keep AppRoot mounted. Its repository listener shows the first-run
    // screen when no backups remain; the root route and background services
    // stay alive either way.
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _commitDeleteRepository(
    ProviderContainer container,
    RepositoryConfig repository,
    PendingRepositoryRemoval pendingRemoval,
  ) async {
    try {
      final configService = container.read(repositoryConfigServiceProvider);
      final syncPolicyService = container.read(syncPolicyServiceProvider);
      final syncPreferences = await container
          .read(syncPreferencesServiceProvider)
          .getSettings();
      await configService.removeRepository(repository.id);
      // Its schedule would keep queueing backups.
      await syncPolicyService.deletePolicy(repository.id);
      container.invalidate(repositoriesProvider);
      if (syncPreferences.syncOnConfigurationChange) {
        try {
          await container
              .read(mirroredRepositorySyncServiceProvider)
              .pushLocalRepositories();
        } catch (_) {
          // Ignore backend sync failures during local removal.
        }
      }
    } on Object catch (error) {
      debugPrint('[RepositorySettings] remove backup failed: $error');
    } finally {
      pendingRemoval.clear(repository.id);
    }
  }

  Future<void> _pushRepositoryUpdate(RepositoryConfig updated) async {
    final syncPreferences = await ref
        .read(syncPreferencesServiceProvider)
        .getSettings();
    if (!syncPreferences.syncOnConfigurationChange) return;
    try {
      await ref
          .read(mirroredRepositorySyncServiceProvider)
          .pushLocalRepositories(onlyRepository: updated);
    } catch (_) {
      // Ignore backend sync failures during local edits.
    }
  }
}

// ---------------------------------------------------------------------------
// Screen-tone settings primitives
// ---------------------------------------------------------------------------

class _InsetHairline extends StatelessWidget {
  const _InsetHairline({required this.color, this.inset = 16});

  final Color color;
  final double inset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: inset),
      child: Divider(height: 1, thickness: 1, color: color),
    );
  }
}

class _SectionNavRow extends StatelessWidget {
  const _SectionNavRow({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return quietTappable(
      onTap: onTap,
      selected: selected,
      child: Container(
        height: 64,
        color: selected ? mono.raised : null,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 15,
                  height: 20 / 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: mono.ink,
                ),
              ),
            ),
            QuietGlyph('chevron-right', size: 16, color: mono.faint),
          ],
        ),
      ),
    );
  }
}

class _DavExpandedBlock extends StatelessWidget {
  const _DavExpandedBlock({
    required this.url,
    required this.onOpen,
    required this.onStop,
  });

  final String url;
  final VoidCallback onOpen;
  final Future<void> Function() onStop;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final titleStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 15,
      height: 20 / 15,
      fontWeight: FontWeight.w600,
      color: mono.ink,
    );
    final bodyStyle = context.toneBody.copyWith(
      fontSize: 12.5,
      height: 17 / 12.5,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 520;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Browse versions over WebDAV',
                      style: titleStyle,
                    ),
                  ),
                  if (wide)
                    ToneLink(
                      label: 'Copy',
                      onTap: () => Clipboard.setData(ClipboardData(text: url)),
                      color: mono.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                    ),
                ],
              ),
            ),
            _InsetHairline(color: mono.line, inset: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: SelectableText(
                url,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 11.5,
                  height: 16 / 11.5,
                  color: mono.muted,
                ),
              ),
            ),
            _InsetHairline(color: mono.line, inset: 16),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Text(
                'The server is bound to localhost with a random token. Anyone '
                'with this URL can read the versions until you stop it.',
                style: bodyStyle,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: wide
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 160,
                        child: ToneButton(
                          label: 'Stop server',
                          onPressed: onStop,
                          kind: ToneButtonKind.danger,
                          compact: true,
                          expand: true,
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: ToneButton(
                            label: 'Open',
                            onPressed: onOpen,
                            kind: ToneButtonKind.secondary,
                            compact: true,
                            expand: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ToneButton(
                            label: 'Stop server',
                            onPressed: onStop,
                            kind: ToneButtonKind.secondary,
                            compact: true,
                            expand: true,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _HairlineNotice extends StatelessWidget {
  const _HairlineNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: mono.line),
          bottom: BorderSide(color: mono.line),
        ),
      ),
      child: Text(
        message,
        style: context.toneBody.copyWith(fontSize: 12.5, height: 17 / 12.5),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sheet primitives
// ---------------------------------------------------------------------------

class _SheetActions extends StatelessWidget {
  const _SheetActions({required this.commitLabel, this.onCommit});

  final String commitLabel;
  final VoidCallback? onCommit;

  @override
  Widget build(BuildContext context) {
    return ToneButton(label: commitLabel, onPressed: onCommit, expand: true);
  }
}

// ---------------------------------------------------------------------------
// Input sheets (D-07, D-08, D-18, D-22)
// ---------------------------------------------------------------------------

class _RenameSheet extends StatefulWidget {
  const _RenameSheet({required this.initialName});

  final String initialName;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter a name');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          label: 'Name',
          controller: _controller,
          autofocus: true,
          errorText: _error,
          onFieldSubmitted: (_) => _submit(),
          trailing: Semantics(
            button: true,
            label: 'Clear',
            child: InkWell(
              onTap: () {
                _controller.clear();
                setState(() => _error = null);
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: QuietGlyph('x', size: 16, color: mono.muted),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        _SheetActions(commitLabel: 'Save', onCommit: _submit),
      ],
    );
  }
}

class _PasswordSheet extends StatefulWidget {
  const _PasswordSheet();

  @override
  State<_PasswordSheet> createState() => _PasswordSheetState();
}

class _PasswordSheetState extends State<_PasswordSheet> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_controller.text.isEmpty) {
      setState(() => _error = 'Please enter the backup password');
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          label: 'New password',
          controller: _controller,
          autofocus: true,
          obscureText: true,
          errorText: _error,
          onFieldSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 24),
        _SheetActions(commitLabel: 'Save', onCommit: _submit),
      ],
    );
  }
}

class _NewKey {
  const _NewKey({
    required this.password,
    required this.username,
    required this.hostname,
  });

  final String password;
  final String username;
  final String hostname;
}

class _AddKeySheet extends StatefulWidget {
  const _AddKeySheet();

  @override
  State<_AddKeySheet> createState() => _AddKeySheetState();
}

class _AddKeySheetState extends State<_AddKeySheet> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _username = TextEditingController();
  final _hostname = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    _username.dispose();
    _hostname.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.length < 8) {
      setState(() => _error = 'Use at least 8 characters.');
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() => _error = 'The passwords do not match.');
      return;
    }
    Navigator.of(context).pop(
      _NewKey(
        password: _password.text,
        username: _username.text.trim(),
        hostname: _hostname.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          label: 'New password',
          controller: _password,
          obscureText: true,
          errorText: _error,
        ),
        const SizedBox(height: 12),
        ToneField(
          label: 'Confirm password',
          controller: _confirm,
          obscureText: true,
        ),
        const SizedBox(height: 12),
        ToneField(label: 'Label / username (optional)', controller: _username),
        const SizedBox(height: 12),
        ToneField(label: 'Hostname (optional)', controller: _hostname),
        const SizedBox(height: 20),
        _SheetActions(commitLabel: 'Add key', onCommit: _submit),
      ],
    );
  }
}

class _CompressionSheet extends StatefulWidget {
  const _CompressionSheet({
    required this.initial,
    required this.globalCompression,
  });

  final String initial;
  final String globalCompression;

  @override
  State<_CompressionSheet> createState() => _CompressionSheetState();
}

class _CompressionSheetState extends State<_CompressionSheet> {
  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final globalLabel = backupCompressionLabel(widget.globalCompression);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneChoiceRow(
              title: 'Use global default',
              selected: _selected.isEmpty,
              onTap: () => setState(() => _selected = ''),
            ),
            for (final mode in backupCompressionModes)
              ToneChoiceRow(
                title: backupCompressionLabel(mode),
                selected: _selected == mode,
                onTap: () => setState(() => _selected = mode),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          _selected.isEmpty ? 'Using global default: $globalLabel' : _selected,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12.5,
            height: 17 / 12.5,
            color: mono.muted,
          ),
        ),
        const SizedBox(height: 24),
        ToneButton(
          label: 'Save',
          expand: true,
          onPressed: () => Navigator.of(context).pop(_selected),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Review sheets (D-11, D-13, D-14, D-16, D-20)
// ---------------------------------------------------------------------------

class _RepairSnapshotsSettings {
  const _RepairSnapshotsSettings({required this.dryRun, required this.forget});

  final bool dryRun;
  final bool forget;
}

class _RepairSnapshotsSheet extends StatefulWidget {
  const _RepairSnapshotsSheet();

  @override
  State<_RepairSnapshotsSheet> createState() => _RepairSnapshotsSheetState();
}

class _RepairSnapshotsSheetState extends State<_RepairSnapshotsSheet> {
  bool _dryRun = true;
  bool _forget = false;
  bool _confirm = false;

  @override
  Widget build(BuildContext context) {
    final gated = _forget && !_dryRun && !_confirm;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneToggleRow(
              title: 'Dry run',
              value: _dryRun,
              onChanged: (value) => setState(() => _dryRun = value),
            ),
            ToneToggleRow(
              title: 'Remove original damaged versions',
              subtitle: 'Forget originals after saving replacements.',
              value: _forget,
              onChanged: (value) {
                setState(() {
                  _forget = value;
                  if (!value) _confirm = false;
                });
              },
            ),
          ],
        ),
        if (_forget && !_dryRun) ...[
          const SizedBox(height: 10),
          ToneCheckboxRow(
            label: 'I understand originals will be removed',
            value: _confirm,
            onChanged: (value) => setState(() => _confirm = value),
          ),
        ],
        const SizedBox(height: 20),
        ToneButton(
          label: _dryRun ? 'Run dry run' : 'Repair',
          expand: true,
          onPressed: gated
              ? null
              : () => Navigator.of(context).pop(
                  _RepairSnapshotsSettings(dryRun: _dryRun, forget: _forget),
                ),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _UnlockSettings {
  const _UnlockSettings({required this.removeAll, required this.confirm});

  final bool removeAll;
  final bool confirm;
}

class _UnlockSheet extends StatefulWidget {
  const _UnlockSheet();

  @override
  State<_UnlockSheet> createState() => _UnlockSheetState();
}

class _UnlockSheetState extends State<_UnlockSheet> {
  bool _removeAll = false;
  bool _confirm = false;

  @override
  Widget build(BuildContext context) {
    final gated = _removeAll && !_confirm;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneToggleRow(
              title: 'Remove all locks',
              subtitle:
                  'Only use when you are sure no backup or cleanup is running.',
              value: _removeAll,
              onChanged: (value) {
                setState(() {
                  _removeAll = value;
                  if (!value) _confirm = false;
                });
              },
            ),
          ],
        ),
        if (_removeAll) ...[
          const SizedBox(height: 12),
          ToneCheckboxRow(
            label: 'I understand this can interrupt other devices',
            value: _confirm,
            onChanged: (value) => setState(() => _confirm = value),
          ),
        ],
        const SizedBox(height: 20),
        ToneButton(
          label: 'Unlock',
          expand: true,
          onPressed: gated
              ? null
              : () => Navigator.of(context).pop(
                  _UnlockSettings(removeAll: _removeAll, confirm: _confirm),
                ),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _UpgradeSheet extends StatelessWidget {
  const _UpgradeSheet();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Update Syncter on every device that uses this backup first: older '
          'versions cannot open it after the upgrade. If the upgrade is '
          'interrupted, run it again.',
          style: context.toneBody,
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Upgrade',
          expand: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}

class _CopySnapshotsSettings {
  const _CopySnapshotsSettings({
    required this.connectionId,
    required this.path,
    required this.password,
    required this.host,
    required this.tags,
  });

  final String connectionId;
  final String path;
  final String password;
  final String host;
  final List<String> tags;
}

class _CopySnapshotsSheet extends StatefulWidget {
  const _CopySnapshotsSheet({required this.connections});

  final List<Connection> connections;

  @override
  State<_CopySnapshotsSheet> createState() => _CopySnapshotsSheetState();
}

class _CopySnapshotsSheetState extends State<_CopySnapshotsSheet> {
  final _path = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();
  final _tags = TextEditingController();
  String? _connectionId;
  bool _showValidation = false;

  @override
  void initState() {
    super.initState();
    if (widget.connections.isNotEmpty) {
      _connectionId = widget.connections.first.id;
    }
  }

  @override
  void dispose() {
    _path.dispose();
    _password.dispose();
    _host.dispose();
    _tags.dispose();
    super.dispose();
  }

  void _submit() {
    if (_connectionId == null ||
        _path.text.trim().isEmpty ||
        _password.text.isEmpty) {
      setState(() => _showValidation = true);
      return;
    }
    Navigator.of(context).pop(
      _CopySnapshotsSettings(
        connectionId: _connectionId!,
        path: _path.text.trim(),
        password: _password.text,
        host: _host.text.trim(),
        tags: _tags.text
            .split(',')
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toList(growable: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneSelectField<String>(
          label: 'Destination connection',
          value: _connectionId,
          options: [
            for (final connection in widget.connections)
              ToneSelectOption(
                value: connection.id,
                label: connection.displayName,
              ),
          ],
          onChanged: (value) => setState(() => _connectionId = value),
        ),
        const SizedBox(height: 12),
        ToneField(label: 'Destination backup path', controller: _path),
        const SizedBox(height: 12),
        ToneField(
          label: 'Destination backup password',
          controller: _password,
          obscureText: true,
        ),
        const SizedBox(height: 12),
        ToneField(label: 'Only this host (optional)', controller: _host),
        const SizedBox(height: 12),
        ToneField(
          label: 'Only these tags (comma separated, optional)',
          controller: _tags,
        ),
        if (_showValidation) ...[
          const SizedBox(height: 12),
          const ToneBanner(
            role: ToneRole.rose,
            icon: 'triangle-alert',
            title: 'Choose a connection, path and destination password.',
          ),
        ],
        const SizedBox(height: 20),
        ToneButton(label: 'Copy', expand: true, onPressed: _submit),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _PruneSettings {
  const _PruneSettings({
    required this.unusedPercent,
    required this.dryRun,
    required this.repackCacheableOnly,
    required this.repackUncompressed,
  });

  final double unusedPercent;
  final bool dryRun;
  final bool repackCacheableOnly;
  final bool repackUncompressed;
}

class _PruneSheet extends StatefulWidget {
  const _PruneSheet();

  @override
  State<_PruneSheet> createState() => _PruneSheetState();
}

class _PruneSheetState extends State<_PruneSheet> {
  double _unusedPercent = 5;
  bool _dryRun = false;
  bool _repackCacheableOnly = false;
  bool _repackUncompressed = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneSelectField<double>(
          label: 'Maximum unused space',
          value: _unusedPercent,
          options: const [
            ToneSelectOption(value: 0, label: '0%'),
            ToneSelectOption(value: 5, label: '5% (default)'),
            ToneSelectOption(value: 10, label: '10%'),
            ToneSelectOption(value: 20, label: '20%'),
            ToneSelectOption(value: 50, label: '50%'),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _unusedPercent = value);
          },
        ),
        const SizedBox(height: 16),
        ToneGroupCard(
          children: [
            ToneToggleRow(
              title: 'Dry run',
              subtitle: 'Show what would be reorganised, remove nothing.',
              value: _dryRun,
              onChanged: (value) => setState(() => _dryRun = value),
            ),
            ToneToggleRow(
              title: 'Reorganise cacheable stored data only',
              value: _repackCacheableOnly,
              onChanged: (value) => setState(() {
                _repackCacheableOnly = value;
                if (value) _repackUncompressed = false;
              }),
            ),
            ToneToggleRow(
              title: 'Reorganise uncompressed stored data',
              value: _repackUncompressed,
              onChanged: (value) => setState(() {
                _repackUncompressed = value;
                if (value) _repackCacheableOnly = false;
              }),
            ),
          ],
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: _dryRun ? 'Preview cleanup' : 'Clean up',
          expand: true,
          onPressed: () => Navigator.of(context).pop(
            _PruneSettings(
              unusedPercent: _unusedPercent,
              dryRun: _dryRun,
              repackCacheableOnly: _repackCacheableOnly,
              repackUncompressed: _repackUncompressed,
            ),
          ),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
