import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../application/repository_setup_controller.dart';

class RepositoryCreateScreen extends ConsumerStatefulWidget {
  final Connection connection;

  const RepositoryCreateScreen({super.key, required this.connection});

  @override
  ConsumerState<RepositoryCreateScreen> createState() =>
      _RepositoryCreateScreenState();
}

class _RepositoryCreateScreenState
    extends ConsumerState<RepositoryCreateScreen> {
  final _pathCtrl = TextEditingController(text: 'restic-backups');
  final _passwordCtrl = TextEditingController();
  bool _isLoading = false;
  bool _handledCompletion = false;
  bool _connectingExisting = false;

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    ref.listen<AsyncValue<RepoSetupProgressState>>(
      repositorySetupControllerProvider,
      (previous, next) {
        final step = next.value?.step ?? RepoSetupStep.idle;
        if (step != RepoSetupStep.done) {
          _handledCompletion = false;
          return;
        }
        if (_handledCompletion) return;
        _handledCompletion = true;
        // Pop the navigator this flow runs in (root or a shell tab).
        final navigator = Navigator.of(context);

        Future.delayed(
          reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
          () {
            if (!mounted) return;
            // Keep AppRoot/VaultGate and background services mounted. The
            // repository listener in AppRoot rebuilds the first-run gate.
            ref.invalidate(repositoriesProvider);
            navigator.popUntil((route) => route.isFirst);
          },
        );
      },
    );

    final setupState = ref.watch(repositorySetupControllerProvider);
    final status = setupState.value ?? const RepoSetupProgressState.idle();
    final modalActive =
        status.step != RepoSetupStep.idle || setupState.hasError;

    return Scaffold(
      body: Stack(
        children: [
          ModalBackground(modalActive: modalActive, child: _buildBody(context)),
          if (modalActive)
            AccessibleModal(
              label: 'Backup setup',
              child: _RepoSetupOverlay(status: status, error: setupState.error),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final provider = widget.connection.provider;
    final isOAuth =
        provider == 'google' || provider == 'onedrive' || provider == 'dropbox';
    final pathLabel = isOAuth ? 'Folder name' : 'Backup folder';

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Create backup location',
            subtitle: 'Connected to ${widget.connection.displayName}',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 40),
          QuietFieldLabel(pathLabel),
          const SizedBox(height: 8),
          TextField(
            key: AppTestKeys.repositoryPath,
            controller: _pathCtrl,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(hintText: 'restic-backups'),
          ),
          const SizedBox(height: 24),
          if (_connectingExisting) ...[
            const QuietFieldLabel('Existing backup password'),
            const SizedBox(height: 8),
            TextField(
              key: AppTestKeys.repositoryPassword,
              controller: _passwordCtrl,
              obscureText: true,
              enabled: !_isLoading,
              decoration: const InputDecoration(
                hintText: 'Password that protects this backup',
                helperText:
                    'Entered once. Syncter keeps it safe with your Syncter '
                    'password.',
              ),
            ),
          ] else
            Text(
              'Syncter creates a random encryption key and keeps it safe with '
              'your Syncter password.',
              style: context.quietHint,
            ),
          const SizedBox(height: 32),
          QuietPrimaryButton(
            key: AppTestKeys.repositoryCreate,
            label: _connectingExisting
                ? 'Connect existing backup'
                : 'Create backup',
            busy: _isLoading,
            onPressed: _connectingExisting ? _onConnectExisting : _onCreateNew,
          ),
          const SizedBox(height: 12),
          QuietLink(
            key: AppTestKeys.repositoryConnect,
            label: _connectingExisting
                ? 'Create a new backup instead'
                : 'Connect an existing backup',
            onTap: _isLoading
                ? null
                : () => setState(() {
                    _connectingExisting = !_connectingExisting;
                    _passwordCtrl.clear();
                  }),
          ),
        ],
      ),
    );
  }

  Future<void> _onCreateNew() async {
    await _setupRepo(isCreate: true);
  }

  Future<void> _onConnectExisting() async {
    await _setupRepo(isCreate: false);
  }

  Future<void> _setupRepo({required bool isCreate}) async {
    final path = _pathCtrl.text.trim();
    if (path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A backup folder is required')),
      );
      return;
    }

    final String repositoryKey;
    if (isCreate) {
      // Random per-backup key; the user never has to invent or remember it.
      repositoryKey = generateRepositoryBackupKey(
        ref.read(vaultServiceProvider),
      );
    } else {
      final password = _passwordCtrl.text.trim();
      if (password.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The existing backup password is required'),
          ),
        );
        return;
      }
      repositoryKey = password;
    }

    setState(() => _isLoading = true);

    try {
      final notifier = ref.read(repositorySetupControllerProvider.notifier);
      final connection = widget.connection;
      final provider = connection.provider;
      final isOAuth =
          provider == 'google' ||
          provider == 'onedrive' ||
          provider == 'dropbox';

      if (isOAuth && isCreate) {
        await notifier.setup(
          connection: connection,
          password: repositoryKey,
          path: path,
        );
      } else {
        await notifier.createFromConnection(
          connection: connection,
          path: path,
          password: repositoryKey,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
    }
  }
}

// ── Repo setup overlay ────────────────────────────────────────────────────────

class _RepoSetupOverlay extends ConsumerWidget {
  final RepoSetupProgressState status;
  final Object? error;

  const _RepoSetupOverlay({required this.status, required this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (error != null) {
      final message = uiErrorMessage(error!);
      return Container(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: AccessibleStatus(
                message: 'Backup setup failed. $message',
                child: QuietEmptyState(
                  title: 'Backup setup failed',
                  body: message,
                  action: QuietLink(
                    label: 'Go back',
                    onTap: () => ref
                        .read(repositorySetupControllerProvider.notifier)
                        .cancel(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Show folder picker when at selectFolder step
    if (status.step == RepoSetupStep.selectFolder) {
      return const _RepoFolderPicker();
    }

    return Container(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: AccessibleStatus(
              message: '${status.title}. ${status.detail}',
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 20),
                  Text(
                    status.title,
                    textAlign: TextAlign.center,
                    style: context.quietTitle,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    status.detail,
                    textAlign: TextAlign.center,
                    style: context.quietBodySm,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Folder picker (reuses _FolderPicker from setup_screen) ──────────────────

class _RepoFolderPicker extends ConsumerWidget {
  const _RepoFolderPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(repositorySetupControllerProvider.notifier);
    final folders = notifier.pendingFolders;
    final repoName = notifier.pendingRepoName;

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Choose a folder',
            subtitle: 'A sub-folder "$repoName" will be created here.',
          ),
          const SizedBox(height: 32),
          QuietRow(
            title: 'Root',
            subtitle: repoName,
            onTap: () => notifier.selectFolder(null),
          ),
          for (final folder in folders)
            QuietRow(
              title: folder.name,
              subtitle: '$repoName inside ${folder.name}',
              onTap: () => notifier.selectFolder(folder.path),
            ),
          const SizedBox(height: 16),
          QuietPrimaryButton(
            label: 'Use this folder',
            onPressed: () => notifier.selectFolder(null),
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: context.quietHair),
        ],
      ),
    );
  }
}
