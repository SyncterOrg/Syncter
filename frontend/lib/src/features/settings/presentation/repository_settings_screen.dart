import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/cancellable_progress.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../connections/data/connection_service.dart';
import '../../sharing/presentation/share_file_screen.dart';
import '../../sharing/presentation/rclone_share_screen.dart';
import '../../sharing/presentation/shares_screen.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../../sync/data/sync_policy_service.dart';
import '../../sync/presentation/sync_policy_screen.dart';
import '../../sync/presentation/sync_settings_screen.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';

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
  bool _isCheckingHealth = false;
  String? _healthResult;

  bool _isPruning = false;

  /// The repository running a health check or cleanup, to cancel it.
  FFIRepository? _maintenanceFfi;
  String? _pruneResult;

  List<RepositoryKeyInfo> _keys = const [];
  bool _keysLoading = true;
  String? _keysError;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository;
    _loadKeys();
  }

  @override
  Widget build(BuildContext context) {
    final repository = _repository;
    final isLocal = repository.type == 'local';
    final operations = RepositoryCapabilities.operationsFor(repository);
    final availability = operations.availability;
    final pruneSupport = operations.prune;
    final subtitle =
        '${isLocal ? 'This device' : 'Cloud storage'} '
        '· ${repository.path}';

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: repository.name,
            subtitle: subtitle,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 40),
          if (!availability.isAvailable) ...[
            _HairlineNotice(
              message:
                  availability.reason ??
                  'This backup is unavailable in the current app variant.',
            ),
            const SizedBox(height: 24),
          ],
          const QuietSectionLabel('Backup'),
          QuietRow(title: 'Rename', onTap: _showRenameDialog),
          QuietRow(
            title: 'Password',
            subtitle: 'Update the saved password for this backup.',
            onTap: _showPasswordDialog,
          ),
          QuietRow(
            title: 'Use this backup',
            subtitle: availability.isAvailable
                ? 'Make this the active backup.'
                : 'Unavailable in this app variant.',
            onTap: availability.isAvailable
                ? () => _activateRepository(context)
                : null,
          ),
          FutureBuilder<String>(
            future: ref
                .read(backupDefaultsServiceProvider)
                .getGlobalCompression(),
            builder: (context, snapshot) {
              final globalCompression = normalizeBackupCompression(
                snapshot.data,
              );
              final repoCompression = repository.defaultCompression.trim();
              final effectiveCompression = repoCompression.isEmpty
                  ? globalCompression
                  : normalizeBackupCompression(repoCompression);

              return QuietRow(
                title: 'Default backup compression',
                subtitle: repoCompression.isEmpty
                    ? 'Inheriting global default: '
                          '${backupCompressionLabel(effectiveCompression)}'
                    : 'Backup default: '
                          '${backupCompressionLabel(effectiveCompression)}',
                onTap: () => _showCompressionDialog(globalCompression),
              );
            },
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Keys'),
          _buildKeysSection(),
          const SizedBox(height: 32),
          const QuietSectionLabel('Sharing'),
          QuietRow(
            title: 'Shared with me / my shares',
            subtitle: 'Open link shares or download account shares.',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SharesScreen()),
            ),
          ),
          QuietRow(
            title: 'Create rclone public link',
            subtitle:
                'Upload an encrypted file and use the backend public link.',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const RcloneShareScreen(),
              ),
            ),
          ),
          QuietRow(
            title: 'Share a file',
            subtitle: 'Encrypt a file and upload it to the share relay.',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ShareFileScreen()),
            ),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Copy'),
          QuietRow(
            title: 'Copy versions to another backup',
            subtitle: 'Replicate every version into a second backup.',
            onTap: _copySnapshots,
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Sync'),
          QuietRow(
            title: 'Sync policy',
            subtitle:
                'Choose what syncs, when it runs, and how conflicts resolve.',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SyncPolicyScreen(repositoryId: repository.id),
              ),
            ),
          ),
          QuietRow(
            title: 'Sync activity',
            subtitle: 'Review recent sync jobs from this device.',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SyncSettingsScreen(),
              ),
            ),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Maintenance'),
          QuietRow(
            title: 'Browse versions over WebDAV',
            subtitle:
                'Serve versions read-only on localhost for Finder, '
                'Explorer, or a video player.',
            onTap: _startWebDav,
          ),
          QuietRow(
            title: 'Repair damaged versions',
            subtitle: 'Remove missing stored data and unreadable directories.',
            onTap: _repairSnapshots,
          ),
          QuietRow(
            title: 'Repair index',
            subtitle: 'Rebuild the index when it is missing or damaged.',
            onTap: _repairIndex,
          ),
          QuietRow(
            title: 'Unlock backup',
            subtitle:
                'Remove leftover locks from interrupted runs, or forcefully '
                'remove all locks.',
            onTap: _unlockRepository,
          ),
          QuietRow(
            title: 'Upgrade backup format',
            subtitle:
                'Use the standard restic format so the restic command-line '
                'tool can open this backup.',
            onTap: _upgradeRepositoryLayout,
          ),
          QuietRow(
            title: 'Health check',
            subtitle: _isCheckingHealth
                ? 'Checking…'
                : (_healthResult == null
                      ? 'Verify this backup.'
                      : 'Status: $_healthResult'),
            trailingChevron: false,
            trailing: _isCheckingHealth
                ? _BusyWithCancel(
                    busyLabel: 'Running backup health check',
                    cancelLabel: 'Cancel health check',
                    onCancel: () =>
                        _maintenanceFfi?.cancelOperation(EngineOperation.check),
                  )
                : _QuietRowAction(
                    label: 'Check',
                    semanticsLabel: 'Run backup health check',
                    onTap: availability.isAvailable ? _runHealthCheck : null,
                  ),
          ),
          QuietRow(
            title: 'Deep health check',
            subtitle: 'Read all stored data. This can take a long time.',
            trailingChevron: false,
            trailing: _isCheckingHealth
                ? null
                : _QuietRowAction(
                    label: 'Deep check',
                    semanticsLabel: 'Read all backup data',
                    onTap: availability.isAvailable ? _confirmDeepCheck : null,
                  ),
          ),
          QuietRow(
            title: 'Clean up old versions',
            subtitle: _isPruning
                ? 'Cleaning up…'
                : (_pruneResult ?? 'Reclaim unused space.'),
            trailingChevron: false,
            trailing: _isPruning
                ? _BusyWithCancel(
                    busyLabel: 'Cleaning up old versions',
                    cancelLabel: 'Cancel cleanup',
                    onCancel: () =>
                        _maintenanceFfi?.cancelOperation(EngineOperation.prune),
                  )
                : _QuietRowAction(
                    label: 'Clean up',
                    semanticsLabel: 'Clean up old versions',
                    onTap: pruneSupport.isAvailable
                        ? () => _showPruneDialog(context)
                        : null,
                  ),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Danger zone'),
          _QuietDangerRow(
            label: 'Remove this backup',
            onTap: () => _confirmDeleteRepo(context),
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Future<void> _activateRepository(BuildContext context) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(_repository.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${_repository.name} is now active.')),
    );
  }

  Future<void> _showRenameDialog() async {
    final controller = TextEditingController(text: _repository.name);
    final formKey = GlobalKey<FormState>();
    final String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Rename'),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              textInputAction: TextInputAction.done,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a name';
                }
                return null;
              },
              onFieldSubmitted: (_) {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (!mounted || name == null || name == _repository.name) return;

    final updated = _repository.copyWith(name: name);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
  }

  Future<void> _showPasswordDialog() async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final String? password;
    try {
      password = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Backup password'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The saved password unlocks this backup location. Changing '
                  'it does not re-encrypt existing backups, so it must match '
                  "the backup's password.",
                  style: context.quietBodySm,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New password'),
                  textInputAction: TextInputAction.done,
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Please enter the backup password';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) {
                    if (formKey.currentState?.validate() ?? false) {
                      Navigator.of(dialogContext).pop(controller.text);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (!mounted || password == null || password == _repository.password) {
      return;
    }

    final updated = _repository.copyWith(password: password);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Backup password updated')));
  }

  Future<void> _confirmDeepCheck() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deep health check?'),
        content: const Text(
          'Syncter will read every data block in this backup. This verifies '
          'the actual backup data but can take a long time and download a lot.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Read all data'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _runHealthCheck(readData: true);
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
      setState(() {
        _isCheckingHealth = false;
        _healthResult = healthy ? 'healthy' : 'issues found';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] health check failed: $error');
      setState(() {
        _isCheckingHealth = false;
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
      await showDialog<void>(
        context: context,
        builder: (_) => _WebDavDialog(
          url: authenticated,
          onStop: session.ffiRepository.stopWebDav,
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback:
                  'Could not start WebDAV. Try again, or restart '
                  'Syncter.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _repairSnapshots() async {
    final settings = await showDialog<_RepairSnapshotsSettings>(
      context: context,
      builder: (_) => const _RepairSnapshotsDialog(),
    );
    if (settings == null || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      if (!mounted) return;
      final ffi = session.ffiRepository;
      final result = await showCancellableProgress(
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            settings.dryRun
                ? 'Would inspect $count version(s).'
                : 'Repaired $count version(s).',
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(error, fallback: 'Version repair failed.'),
          ),
        ),
      );
    }
  }

  Future<void> _repairIndex() async {
    final settings = await showDialog<_RepairSettings>(
      context: context,
      builder: (_) => const _RepairDialog(),
    );
    if (settings == null || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      await session.ffiRepository.repairIndex(
        session.repository.password,
        readAllPacks: settings.readAllPacks,
        confirm: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Backup index repaired.')));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(error, fallback: 'Index repair failed.'),
          ),
        ),
      );
    }
  }

  Future<void> _unlockRepository() async {
    final settings = await showDialog<_UnlockSettings>(
      context: context,
      builder: (_) => const _UnlockDialog(),
    );
    if (settings == null || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final removed = await session.ffiRepository.unlockRepository(
        session.repository.password,
        removeAll: settings.removeAll,
        confirm: settings.removeAll && settings.confirm,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed == 0
                ? 'No locks removed.'
                : 'Removed $removed lock${removed == 1 ? '' : 's'}.',
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(uiErrorMessage(error, fallback: 'Unlock failed.')),
        ),
      );
    }
  }

  Future<void> _upgradeRepositoryLayout() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      final status = await session.ffiRepository.repositoryLayout();
      if (!mounted) return;
      if (status['upgrade_available'] != true) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('This backup already uses the standard format.'),
          ),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Upgrade backup format?'),
          content: const Text(
            'Files are moved into the standard restic layout, so the restic '
            'command-line tool can open this backup. Nothing is re-uploaded '
            'where the storage provider supports moves.\n\n'
            'Update Syncter on every device that uses this backup first: '
            'older versions cannot open it after the upgrade. If the upgrade '
            'is interrupted, run it again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Upgrade'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final ffi = session.ffiRepository;
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _LayoutUpgradeProgressDialog(
          upgrade: ffi.upgradeRepositoryLayout(session.repository.password),
          poll: ffi.upgradeRepositoryLayoutProgress,
          onCancel: () => ffi.cancelOperation(EngineOperation.layout),
        ),
      );
      if (!mounted || result == null) return;
      final moved = (result['moved'] as num?)?.toInt() ?? 0;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Backup upgraded to the standard format ($moved files moved).',
          ),
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(uiErrorMessage(error, fallback: 'Upgrade failed.')),
        ),
      );
    }
  }

  Future<void> _copySnapshots() async {
    List<Connection> connections;
    try {
      connections = await ref
          .read(connectionServiceProvider)
          .getAllConnections();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback:
                  'Could not load connections. Try '
                  'again.',
            ),
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    final settings = await showDialog<_CopySnapshotsSettings>(
      context: context,
      builder: (_) => _CopySnapshotsDialog(
        connections: connections,
        sourceName: _repository.name,
      ),
    );
    if (settings == null || !mounted) return;
    final connection = connections
        .where((entry) => entry.id == settings.connectionId)
        .firstOrNull;
    if (connection == null) return;
    if (connection.rcloneConfig.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This connection has no rclone config.')),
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
      final copyFuture = session.ffiRepository.copySnapshots(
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
      if (!mounted) return;
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CopyProgressDialog(
          copyFuture: copyFuture,
          poll: session.ffiRepository.copyProgress,
          onCancel: session.ffiRepository.cancelCopy,
        ),
      );
      if (result == null) return;
      final copied = (result['copied'] as List?)?.length ?? 0;
      final skipped = (result['skipped'] as List?)?.length ?? 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Copied $copied version(s); skipped $skipped.')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(error, fallback: 'Version copy failed.'),
          ),
        ),
      );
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
    final value = await showDialog<_NewKey>(
      context: context,
      builder: (_) => const _AddKeyDialog(),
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added backup key ${id.substring(0, 8)}.')),
      );
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback:
                  'Could not add the key. Check it '
                  'and try again.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _removeKey(RepositoryKeyInfo key) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove backup key?'),
        content: Text(
          'Remove key ${key.shortId}? Any device using this password will lose '
          'access.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);
      await session.ffiRepository.removeKey(
        password: session.repository.password,
        id: key.id,
      );
      await _loadKeys();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Could not remove the key. Try again.',
            ),
          ),
        ),
      );
    }
  }

  Widget _buildKeysSection() {
    if (_keysLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(),
      );
    }
    if (_keysError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_keysError!, style: context.quietBodySm),
          QuietLink(label: 'Retry', onTap: _loadKeys),
        ],
      );
    }
    return Column(
      children: [
        for (final key in _keys)
          QuietRow(
            title: key.current ? '${key.shortId} · current' : key.shortId,
            subtitle:
                '${key.username.isEmpty ? 'user' : key.username}'
                '${key.hostname.isEmpty ? '' : '@${key.hostname}'}',
            trailingChevron: false,
            trailing: key.current
                ? null
                : TextButton(
                    onPressed: () => _removeKey(key),
                    child: const Text('Remove'),
                  ),
          ),
        QuietRow(
          title: 'Add password key',
          subtitle: 'Add another password that can unlock this backup.',
          onTap: _addKey,
        ),
      ],
    );
  }

  Future<void> _showPruneDialog(BuildContext context) async {
    final settings = await showDialog<_PruneSettings>(
      context: context,
      builder: (_) => const _PruneDialog(),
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
      setState(() {
        _isPruning = false;
        _pruneResult = settings.dryRun
            ? 'Cleanup preview complete. No data was removed.'
            : 'Cleanup completed successfully';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] prune failed: $error');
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
    final availability = RepositoryCapabilities.describe(repository);
    final deleteMessage = _deleteRepositoryMessage(repository, availability);

    showDialog(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        var removing = false;
        return StatefulBuilder(
          builder: (builderContext, setDialogState) {
            return AlertDialog(
              title: const Text('Remove backup'),
              content: Text(deleteMessage),
              actions: [
                TextButton(
                  onPressed: removing
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                  ),
                  onPressed: removing
                      ? null
                      : () async {
                          if (removing) return;
                          setDialogState(() => removing = true);
                          try {
                            await ref
                                .read(repositoryConfigServiceProvider)
                                .removeRepository(_repository.id);
                            // Its schedule would keep queueing backups.
                            await ref
                                .read(syncPolicyServiceProvider)
                                .deletePolicy(_repository.id);
                            ref.invalidate(repositoriesProvider);
                            final syncPreferences = await ref
                                .read(syncPreferencesServiceProvider)
                                .getSettings();
                            if (syncPreferences.syncOnConfigurationChange) {
                              try {
                                await ref
                                    .read(mirroredRepositorySyncServiceProvider)
                                    .pushLocalRepositories();
                              } catch (_) {
                                // Ignore backend sync failures during local removal.
                              }
                            }
                          } finally {
                            if (dialogContext.mounted) {
                              setDialogState(() => removing = false);
                            }
                          }
                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                          if (!context.mounted) return;
                          // Keep AppRoot mounted. Its repository listener shows
                          // the first-run screen when no backups remain; the
                          // root route and background services stay alive
                          // either way.
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        },
                  child: removing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            semanticsLabel: 'Removing backup',
                          ),
                        )
                      : const Text('Remove'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _deleteRepositoryMessage(
    RepositoryConfig repository,
    RepositoryAvailability availability,
  ) {
    if (repository.type == 'local' && availability.deletesStoredData) {
      return 'This will permanently delete the backup directory and all data stored inside it. This cannot be undone.';
    }

    if (repository.type == 'local') {
      return 'This will remove the backup from this app only. The underlying backup data will remain on the machine where it was created.';
    }

    return 'This removes the backup from this app only. It does not delete versions or data stored in the destination.';
  }

  Future<void> _showCompressionDialog(String globalCompression) async {
    var selected = _repository.defaultCompression.trim();

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Backup Compression Default'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _DialogChoiceRow(
                    label: 'Use global default',
                    selected: selected.isEmpty,
                    onTap: () => setDialogState(() => selected = ''),
                  ),
                  for (final mode in backupCompressionModes)
                    _DialogChoiceRow(
                      label: backupCompressionLabel(mode),
                      selected: selected == mode,
                      onTap: () => setDialogState(() => selected = mode),
                    ),
                  const SizedBox(height: 14),
                  Text(
                    selected.isEmpty
                        ? 'Using global default: '
                              '${backupCompressionLabel(globalCompression)}'
                        : selected,
                    style: context.quietBodySm,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final updated = _repository.copyWith(
                      defaultCompression: selected,
                    );
                    await ref
                        .read(repositoryConfigServiceProvider)
                        .addRepository(updated);
                    ref.invalidate(repositoriesProvider);
                    await _pushRepositoryUpdate(updated);
                    if (!mounted) return;
                    setState(() => _repository = updated);
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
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

class _WebDavDialog extends StatefulWidget {
  const _WebDavDialog({required this.url, required this.onStop});

  final String url;
  final Future<void> Function() onStop;

  @override
  State<_WebDavDialog> createState() => _WebDavDialogState();
}

class _WebDavDialogState extends State<_WebDavDialog> {
  bool _stopped = false;

  Future<void> _open() async {
    await launchUrl(
      Uri.parse(widget.url),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _stop() async {
    await widget.onStop();
    if (mounted) {
      setState(() => _stopped = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('WebDAV versions'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'The server is bound to localhost with a random token. Anyone with '
            'this URL can read the versions until you stop it.',
          ),
          const SizedBox(height: 12),
          SelectableText(widget.url),
          if (_stopped) ...[
            const SizedBox(height: 12),
            const Text('Server stopped.'),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _stopped ? null : _stop,
          child: const Text('Stop server'),
        ),
        FilledButton(
          onPressed: _stopped ? null : _open,
          child: const Text('Open'),
        ),
      ],
    );
  }
}

class _RepairSnapshotsSettings {
  const _RepairSnapshotsSettings({required this.dryRun, required this.forget});

  final bool dryRun;
  final bool forget;
}

class _RepairSnapshotsDialog extends StatefulWidget {
  const _RepairSnapshotsDialog();

  @override
  State<_RepairSnapshotsDialog> createState() => _RepairSnapshotsDialogState();
}

class _RepairSnapshotsDialogState extends State<_RepairSnapshotsDialog> {
  bool _dryRun = true;
  bool _forget = false;
  bool _confirm = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Repair damaged versions'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Creates replacement versions with missing stored data and '
            'unreadable directories removed. This can cause data loss. Copy '
            'the backup first and run a dry run.',
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dry run'),
            value: _dryRun,
            onChanged: (value) => setState(() => _dryRun = value),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remove original damaged versions'),
            subtitle: const Text('Forget originals after saving replacements.'),
            value: _forget,
            onChanged: (value) {
              setState(() {
                _forget = value;
                if (!value) _confirm = false;
              });
            },
          ),
          if (_forget && !_dryRun)
            CheckboxListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('I understand originals will be removed'),
              value: _confirm,
              onChanged: (value) => setState(() => _confirm = value ?? false),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _forget && !_dryRun && !_confirm
              ? null
              : () => Navigator.pop(
                  context,
                  _RepairSnapshotsSettings(dryRun: _dryRun, forget: _forget),
                ),
          child: Text(_dryRun ? 'Run dry run' : 'Repair'),
        ),
      ],
    );
  }
}

class _RepairSettings {
  const _RepairSettings({required this.readAllPacks});

  final bool readAllPacks;
}

class _RepairDialog extends StatefulWidget {
  const _RepairDialog();

  @override
  State<_RepairDialog> createState() => _RepairDialogState();
}

class _RepairDialogState extends State<_RepairDialog> {
  bool _readAllPacks = false;
  bool _confirm = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Repair backup index'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Rebuilds the index from the stored data. This can take a long '
            'time on large backups and should not run during a backup.',
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Read all stored data'),
            subtitle: const Text(
              'Slower, but recovers data that is missing from the current '
              'index.',
            ),
            value: _readAllPacks,
            onChanged: (value) => setState(() => _readAllPacks = value),
          ),
          CheckboxListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('I understand this modifies backup metadata'),
            value: _confirm,
            onChanged: (value) => setState(() => _confirm = value ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _confirm
              ? () => Navigator.pop(
                  context,
                  _RepairSettings(readAllPacks: _readAllPacks),
                )
              : null,
          child: const Text('Repair'),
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

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog();

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  bool _removeAll = false;
  bool _confirm = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Unlock backup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Interrupted runs leave leftover locks behind. Removing all locks '
            'can interrupt another device that is still working.',
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remove all locks'),
            subtitle: const Text(
              'Only use when you are sure no backup or cleanup is running.',
            ),
            value: _removeAll,
            onChanged: (value) => setState(() {
              _removeAll = value;
              if (!value) _confirm = false;
            }),
          ),
          if (_removeAll)
            CheckboxListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'I understand this can interrupt other devices',
              ),
              value: _confirm,
              onChanged: (value) => setState(() => _confirm = value ?? false),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _removeAll && !_confirm
              ? null
              : () => Navigator.pop(
                  context,
                  _UnlockSettings(removeAll: _removeAll, confirm: _confirm),
                ),
          child: const Text('Unlock'),
        ),
      ],
    );
  }
}

class _LayoutUpgradeProgressDialog extends StatefulWidget {
  const _LayoutUpgradeProgressDialog({
    required this.upgrade,
    required this.poll,
    required this.onCancel,
  });

  final Future<Map<String, dynamic>> upgrade;
  final Future<Map<String, dynamic>> Function() poll;
  final Future<void> Function() onCancel;

  @override
  State<_LayoutUpgradeProgressDialog> createState() =>
      _LayoutUpgradeProgressDialogState();
}

class _LayoutUpgradeProgressDialogState
    extends State<_LayoutUpgradeProgressDialog> {
  Timer? _timer;
  bool _polling = false;
  int _total = 0;
  int _moved = 0;
  String? _error;
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _poll());
    widget.upgrade
        .then((result) {
          if (mounted) Navigator.pop(context, result);
        })
        .catchError((Object error) {
          _timer?.cancel();
          if (mounted) setState(() => _error = uiErrorMessage(error));
        });
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final progress = await widget.poll();
      if (!mounted) return;
      setState(() {
        _total = (progress['total'] as num?)?.toInt() ?? _total;
        _moved = (progress['moved'] as num?)?.toInt() ?? _moved;
      });
    } on Object {
      // Best effort; the upgrade future reports real errors.
    } finally {
      _polling = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double? fraction = _total > 0
        ? (_moved / _total).clamp(0.0, 1.0).toDouble()
        : null;
    return AlertDialog(
      title: const Text('Upgrading backup format'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _error == null
            ? [
                LinearProgressIndicator(value: fraction),
                const SizedBox(height: 16),
                Text(
                  _total > 0 ? '$_moved of $_total files moved' : 'Preparing…',
                ),
              ]
            : [
                Text('Upgrade stopped: $_error'),
                const SizedBox(height: 8),
                const Text('The backup stays readable. Run the upgrade again.'),
              ],
      ),
      actions: _error == null
          ? [
              TextButton(
                onPressed: _cancelling
                    ? null
                    : () {
                        setState(() => _cancelling = true);
                        widget.onCancel();
                      },
                child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
    );
  }
}

class _CopyProgressDialog extends StatefulWidget {
  const _CopyProgressDialog({
    required this.copyFuture,
    required this.poll,
    required this.onCancel,
  });

  final Future<Map<String, dynamic>> copyFuture;
  final Future<Map<String, dynamic>> Function() poll;
  final Future<void> Function() onCancel;

  @override
  State<_CopyProgressDialog> createState() => _CopyProgressDialogState();
}

class _CopyProgressDialogState extends State<_CopyProgressDialog> {
  Timer? _timer;
  Map<String, dynamic> _stats = const {};
  String? _error;
  bool _cancelling = false;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 600), (_) => _poll());
    widget.copyFuture
        .then((result) {
          if (mounted) Navigator.pop(context, result);
        })
        .catchError((Object error) {
          if (mounted) {
            setState(() => _error = error.toString());
            _timer?.cancel();
          }
        });
  }

  Future<void> _poll() async {
    // Timer.periodic does not wait for the previous tick's future.
    if (_polling) return;
    _polling = true;
    try {
      final progress = await widget.poll();
      final stats = progress['stats'];
      if (mounted && stats is Map) {
        setState(() => _stats = Map<String, dynamic>.from(stats));
      }
    } on Object {
      // Progress polling is best-effort; the copy future reports real errors.
    } finally {
      _polling = false;
    }
  }

  Future<void> _cancel() async {
    setState(() => _cancelling = true);
    try {
      await widget.onCancel();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshots = _stats['snapshots'] ?? 0;
    final dataBlobs = _stats['data_blobs'] ?? 0;
    final treeBlobs = _stats['tree_blobs'] ?? 0;
    final skipped = (_stats['skipped'] as num?)?.toInt() ?? 0;
    final packsTotal = (_stats['packs_total'] as num?)?.toInt() ?? 0;
    final packsCopied = (_stats['packs_copied'] as num?)?.toInt() ?? 0;
    // Null (indeterminate) until the first snapshot's trees are scanned.
    final double? fraction = packsTotal > 0
        ? (packsCopied / packsTotal).clamp(0.0, 1.0).toDouble()
        : null;
    return AlertDialog(
      title: const Text('Copying versions'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error == null) ...[
            LinearProgressIndicator(value: fraction),
            const SizedBox(height: 16),
            Text('$snapshots versions'),
            Text('$dataBlobs data blocks'),
            Text('$treeBlobs structure blocks'),
            if (skipped > 0) Text('$skipped already in destination'),
            const SizedBox(height: 12),
            const Text(
              'You can cancel, but the current copy may still finish.',
            ),
          ] else ...[
            Text('Copy failed: $_error'),
          ],
        ],
      ),
      actions: _error == null
          ? [
              TextButton(
                onPressed: _cancelling ? null : _cancel,
                child: Text(_cancelling ? 'Cancelling…' : 'Cancel'),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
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

class _CopySnapshotsDialog extends StatefulWidget {
  const _CopySnapshotsDialog({
    required this.connections,
    required this.sourceName,
  });

  final List<Connection> connections;
  final String sourceName;

  @override
  State<_CopySnapshotsDialog> createState() => _CopySnapshotsDialogState();
}

class _CopySnapshotsDialogState extends State<_CopySnapshotsDialog> {
  final _path = TextEditingController();
  final _password = TextEditingController();
  final _host = TextEditingController();
  final _tags = TextEditingController();
  String? _connectionId;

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
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Choose a connection, path and destination password.'),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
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
    return AlertDialog(
      title: const Text('Copy versions'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Copy versions from ${widget.sourceName} into another backup. '
              'Existing copies are skipped.',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _connectionId,
              decoration: const InputDecoration(
                labelText: 'Destination connection',
              ),
              items: [
                for (final connection in widget.connections)
                  DropdownMenuItem(
                    value: connection.id,
                    child: Text(connection.displayName),
                  ),
              ],
              onChanged: (value) => setState(() => _connectionId = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _path,
              decoration: const InputDecoration(
                labelText: 'Destination backup path',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Destination backup password',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _host,
              decoration: const InputDecoration(
                labelText: 'Only this host (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Only these tags (comma separated, optional)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Copy')),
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

class _AddKeyDialog extends StatefulWidget {
  const _AddKeyDialog();

  @override
  State<_AddKeyDialog> createState() => _AddKeyDialogState();
}

class _AddKeyDialogState extends State<_AddKeyDialog> {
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
    Navigator.pop(
      context,
      _NewKey(
        password: _password.text,
        username: _username.text.trim(),
        hostname: _hostname.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add backup key'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New password'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Confirm password'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _username,
              decoration: const InputDecoration(
                labelText: 'Label / username (optional)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hostname,
              decoration: const InputDecoration(
                labelText: 'Hostname (optional)',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add key')),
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

class _PruneDialog extends StatefulWidget {
  const _PruneDialog();

  @override
  State<_PruneDialog> createState() => _PruneDialogState();
}

class _PruneDialogState extends State<_PruneDialog> {
  double _unusedPercent = 5;
  bool _dryRun = false;
  bool _repackCacheableOnly = false;
  bool _repackUncompressed = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Clean Up Backup'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Removes unused data and reorganises stored data to free space. '
              'This does not remove versions.',
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<double>(
              initialValue: _unusedPercent,
              decoration: const InputDecoration(
                labelText: 'Maximum unused space',
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('0%')),
                DropdownMenuItem(value: 5, child: Text('5% (default)')),
                DropdownMenuItem(value: 10, child: Text('10%')),
                DropdownMenuItem(value: 20, child: Text('20%')),
                DropdownMenuItem(value: 50, child: Text('50%')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _unusedPercent = value);
              },
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Dry run'),
              subtitle: const Text(
                'Show what would be reorganised, remove nothing.',
              ),
              value: _dryRun,
              onChanged: (value) => setState(() => _dryRun = value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Reorganise cacheable stored data only'),
              value: _repackCacheableOnly,
              onChanged: (value) => setState(() {
                _repackCacheableOnly = value;
                if (value) _repackUncompressed = false;
              }),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Reorganise uncompressed stored data'),
              value: _repackUncompressed,
              onChanged: (value) => setState(() {
                _repackUncompressed = value;
                if (value) _repackCacheableOnly = false;
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(
              context,
              _PruneSettings(
                unusedPercent: _unusedPercent,
                dryRun: _dryRun,
                repackCacheableOnly: _repackCacheableOnly,
                repackUncompressed: _repackUncompressed,
              ),
            );
          },
          child: Text(_dryRun ? 'Preview cleanup' : 'Clean up'),
        ),
      ],
    );
  }
}

/// A row's spinner while its operation runs, with a Cancel link.
class _BusyWithCancel extends StatelessWidget {
  const _BusyWithCancel({
    required this.busyLabel,
    required this.cancelLabel,
    required this.onCancel,
  });

  final String busyLabel;
  final String cancelLabel;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: busyLabel,
          ),
        ),
        const SizedBox(width: 12),
        _QuietRowAction(
          label: 'Cancel',
          semanticsLabel: cancelLabel,
          onTap: onCancel,
        ),
      ],
    );
  }
}

class _QuietRowAction extends StatelessWidget {
  const _QuietRowAction({
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
  });

  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: QuietLink(label: label, onTap: onTap),
    );
  }
}

class _QuietDangerRow extends StatelessWidget {
  const _QuietDangerRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: Text(
            label,
            style: context.quietTitle.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      ),
    );
  }
}

class _HairlineNotice extends StatelessWidget {
  const _HairlineNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.quietHair),
          bottom: BorderSide(color: context.quietHair),
        ),
      ),
      child: Text(message, style: context.quietBodySm),
    );
  }
}

class _DialogChoiceRow extends StatelessWidget {
  const _DialogChoiceRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: context.quietBody.copyWith(color: context.quietInk),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 12),
                QuietIcon('check', size: 16, color: context.quietInk),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
