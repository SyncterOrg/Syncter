import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/presentation/dashboard_screen.dart';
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
        final navigator = Navigator.of(context, rootNavigator: true);

        Future.delayed(
          reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
          () {
            if (!mounted) return;
            navigator.pushAndRemoveUntil(
              MaterialPageRoute(builder: (_) => const DashboardScreen()),
              (route) => false,
            );
          },
        );
      },
    );

    final setupState = ref.watch(repositorySetupControllerProvider);
    final status = setupState.value ?? const RepoSetupProgressState.idle();
    final modalActive =
        status.step != RepoSetupStep.idle || setupState.hasError;

    return Scaffold(
      appBar: AppBar(title: Text('Set up ${widget.connection.displayName}')),
      body: Stack(
        children: [
          ModalBackground(modalActive: modalActive, child: _buildBody(context)),
          if (modalActive)
            AccessibleModal(
              label: 'Repository setup',
              child: _RepoSetupOverlay(status: status, error: setupState.error),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    final provider = widget.connection.provider;
    final isOAuth =
        provider == 'google' || provider == 'onedrive' || provider == 'dropbox';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(appTheme.cardRadius),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(
                      alpha: appTheme.borderOpacity,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: cs.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Connected to ${widget.connection.displayName}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              if (isOAuth) ...[
                Text(
                  'Repository folder name',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'A folder with this name will be created where you choose after setup.',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: AppTestKeys.repositoryPath,
                  controller: _pathCtrl,
                  decoration: InputDecoration(
                    hintText: 'restic-backups',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ] else ...[
                Text(
                  'Repository path',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: AppTestKeys.repositoryPath,
                  controller: _pathCtrl,
                  decoration: InputDecoration(
                    hintText: 'restic-backups',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              Text(
                'Encryption password',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: AppTestKeys.repositoryPassword,
                controller: _passwordCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  hintText: 'Choose a strong password',
                  helperText: 'Required to access your backup',
                  helperMaxLines: 2,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 520;
                  final buttons = [
                    OutlinedButton(
                      key: AppTestKeys.repositoryCreate,
                      onPressed: _isLoading ? null : _onCreateNew,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Create New'),
                    ),
                    FilledButton(
                      key: AppTestKeys.repositoryConnect,
                      onPressed: _isLoading ? null : _onConnectExisting,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Connect Existing'),
                    ),
                  ];

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        buttons.first,
                        const SizedBox(height: 12),
                        buttons.last,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: buttons.first),
                      const SizedBox(width: 12),
                      Expanded(child: buttons.last),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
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
    final password = _passwordCtrl.text.trim();

    if (path.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Path and password are required')),
      );
      return;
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
        await notifier.setup(connection: connection, password: password);
      } else {
        await notifier.createFromConnection(
          connection: connection,
          path: path,
          password: password,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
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
    final cs = Theme.of(context).colorScheme;

    if (error != null) {
      return Container(
        color: cs.surface.withValues(alpha: 0.95),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: AccessibleStatus(
              message: 'Repository setup failed. $error',
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline_rounded, color: cs.error, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    'Repository setup failed',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text('$error', textAlign: TextAlign.center),
                  const SizedBox(height: 20),
                  OutlinedButton(
                    onPressed: () => ref
                        .read(repositorySetupControllerProvider.notifier)
                        .cancel(),
                    child: const Text('Go back'),
                  ),
                ],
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
      color: cs.surface.withValues(alpha: 0.95),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: AccessibleStatus(
            message: '${status.title}. ${status.detail}',
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(
                  status.title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  status.detail,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: cs.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ],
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

    return Container(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
      child: SafeArea(
        child: Column(
          children: [
            AppBar(
              title: const Text('Choose a folder'),
              automaticallyImplyLeading: false,
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  const SizedBox(height: 8),
                  Text(
                    'A sub-folder "$repoName" will be created here:',
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ListTile(
                    leading: const Icon(Icons.home_rounded),
                    title: const Text('Root'),
                    subtitle: Text(repoName),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 14),
                    onTap: () => notifier.selectFolder(null),
                  ),
                  const Divider(),
                  for (final folder in folders)
                    ListTile(
                      leading: const Icon(Icons.folder_rounded),
                      title: Text(folder.name),
                      subtitle: Text('$repoName inside ${folder.name}'),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 14),
                      onTap: () => notifier.selectFolder(folder.path),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
