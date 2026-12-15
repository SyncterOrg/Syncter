import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../application/repository_setup_controller.dart';

const _securityNoteCreate =
    'Syncter creates a random encryption key for this backup and keeps it safe '
    'with your Syncter password.';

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
  bool _obscurePassword = true;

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

    return Scaffold(
      backgroundColor: context.mono.canvas,
      body: SafeArea(
        child: setupState.error != null
            ? _SetupErrorView(
                error: setupState.error!,
                connectionName: widget.connection.displayName,
              )
            : status.step == RepoSetupStep.selectFolder
            ? const _RepoFolderPicker()
            : status.step != RepoSetupStep.idle
            ? _SetupProgressView(
                status: status,
                connectionName: widget.connection.displayName,
              )
            : _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final provider = widget.connection.provider;
    final isOAuth =
        provider == 'google' || provider == 'onedrive' || provider == 'dropbox';
    final pathLabel = isOAuth ? 'Folder name' : 'Backup folder';

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: 'Create backup location',
          subtitle: 'Connected to ${widget.connection.displayName}',
          onBack: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(height: 24),
        ToneField(
          controller: _pathCtrl,
          fieldKey: AppTestKeys.repositoryPath,
          label: pathLabel,
          hint: 'restic-backups',
          enabled: !_isLoading,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 16),
        if (_connectingExisting) ...[
          ToneField(
            controller: _passwordCtrl,
            fieldKey: AppTestKeys.repositoryPassword,
            label: 'Existing backup password',
            hint: 'Password that protects this backup',
            note: 'Entered once. Syncter keeps it safe with your Syncter password.',
            obscureText: _obscurePassword,
            enabled: !_isLoading,
            textInputAction: TextInputAction.done,
            trailing: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
              icon: QuietGlyph(
                _obscurePassword ? 'eye' : 'eye-off',
                size: 18,
                color: context.mono.muted,
              ),
            ),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AppTestKeys.repositoryCreate,
            label: 'Connect existing backup',
            loading: _isLoading,
            expand: true,
            onPressed: _onConnectExisting,
          ),
          const SizedBox(height: 4),
          Center(
            child: ToneLink(
              key: AppTestKeys.repositoryConnect,
              label: 'Create a new backup instead',
              muted: true,
              centered: true,
              onTap: _isLoading
                  ? null
                  : () => setState(() {
                      _connectingExisting = !_connectingExisting;
                      _passwordCtrl.clear();
                    }),
            ),
          ),
        ] else ...[
          Text(
            _securityNoteCreate,
            style: context.toneBody.copyWith(fontSize: 12.5, height: 17 / 12.5),
          ),
          const SizedBox(height: 24),
          ToneButton(
            key: AppTestKeys.repositoryCreate,
            label: 'Create backup',
            loading: _isLoading,
            expand: true,
            onPressed: _onCreateNew,
          ),
          const SizedBox(height: 4),
          Center(
            child: ToneLink(
              key: AppTestKeys.repositoryConnect,
              label: 'Connect an existing backup',
              muted: true,
              centered: true,
              onTap: _isLoading
                  ? null
                  : () => setState(() {
                      _connectingExisting = !_connectingExisting;
                      _passwordCtrl.clear();
                    }),
            ),
          ),
        ],
      ],
    );

    final wide = MediaQuery.sizeOf(context).width >= 1200;
    return QuietPage(
      maxWidth: wide ? 1200 : 560,
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 600, child: form),
                const SizedBox(width: 40),
                const Expanded(child: _SecurityArtCard()),
              ],
            )
          : form,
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
      showToneToast(
        context,
        message: 'A backup folder is required',
        type: ToneToastType.warning,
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
        showToneToast(
          context,
          message: 'The existing backup password is required',
          type: ToneToastType.warning,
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
      showToneToast(
        context,
        message: uiErrorMessage(error),
        type: ToneToastType.error,
      );
    }
  }
}

class _SecurityArtCard extends StatelessWidget {
  const _SecurityArtCard();

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      height: 684,
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ToneSectionLabel('Security'),
          const SizedBox(height: 4),
          Text(_securityNoteCreate, style: context.toneBody),
          const SizedBox(height: 24),
          const Expanded(
            child: Center(
              child: ToneIllustration(ToneIllustrationSubject.first, size: 460),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Repo setup progress / error (in-screen states) ────────────────────────────

class _SetupProgressView extends ConsumerWidget {
  final RepoSetupProgressState status;
  final String connectionName;

  const _SetupProgressView({
    required this.status,
    required this.connectionName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = status.totalStages > 0 ? status.totalStages : 4;
    final current = status.currentStage < 1
        ? 1
        : status.currentStage.clamp(1, total);
    final active = (current - 1).clamp(0, total - 1);
    final fraction = total == 0 ? 0.0 : current / total;
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    void cancel() =>
        ref.read(repositorySetupControllerProvider.notifier).cancel();

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ToneSteps(count: total, active: active, role: ToneRole.cloud),
        const SizedBox(height: 24),
        if (!wide) ...[
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.first, size: 240),
          ),
          const SizedBox(height: 20),
        ],
        Text(
          status.title,
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: wide
              ? context.toneCardTitle.copyWith(fontSize: 24)
              : context.toneSheetTitle,
        ),
        const SizedBox(height: 8),
        Text(
          status.detail,
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: context.toneBody,
        ),
        const SizedBox(height: 20),
        ToneProgressBar(value: fraction.clamp(0.0, 1.0), role: ToneRole.cloud),
        if (wide) ...[
          const SizedBox(height: 8),
          Text(
            'Step $current of $total',
            style: context.toneCaption.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (wide)
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 160,
              child: ToneButton(
                label: 'Cancel',
                kind: ToneButtonKind.quiet,
                compact: true,
                onPressed: cancel,
              ),
            ),
          )
        else
          Center(
            child: ToneButton(
              label: 'Cancel',
              kind: ToneButtonKind.quiet,
              onPressed: cancel,
            ),
          ),
      ],
    );

    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 48,
        child: AccessibleStatus(
          message: '${status.title}. ${status.detail}',
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 600,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TonePushedHeader(
                      title: 'Create backup location',
                      subtitle: 'Connected to $connectionName',
                      onBack: cancel,
                    ),
                    const SizedBox(height: 24),
                    content,
                  ],
                ),
              ),
              const SizedBox(width: 40),
              Expanded(
                child: Container(
                  height: 684,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: context.mono.surface,
                    border: Border.all(color: context.mono.line),
                    borderRadius: BorderRadius.circular(ToneRadius.card),
                  ),
                  child: const Center(
                    child: ToneIllustration(
                      ToneIllustrationSubject.first,
                      size: 420,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return QuietPage(
      maxWidth: 560,
      vertical: 48,
      child: AccessibleStatus(
        message: '${status.title}. ${status.detail}',
        child: content,
      ),
    );
  }
}

class _SetupErrorView extends ConsumerWidget {
  final Object error;
  final String connectionName;

  const _SetupErrorView({required this.error, required this.connectionName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = uiErrorMessage(error);
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    void cancel() =>
        ref.read(repositorySetupControllerProvider.notifier).cancel();
    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 48,
        child: AccessibleStatus(
          message: 'Backup setup failed. $message',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TonePushedHeader(
                title: 'Create backup location',
                subtitle: 'Connected to $connectionName',
                onBack: cancel,
              ),
              const SizedBox(height: 48),
              ToneEmptyState(
                subject: ToneIllustrationSubject.error,
                title: 'Backup setup failed',
                body: message,
                actionLabel: 'Go back',
                onAction: cancel,
                maxArtWidth: 320,
              ),
            ],
          ),
        ),
      );
    }
    return QuietPage(
      maxWidth: 560,
      vertical: 48,
      child: AccessibleStatus(
        message: 'Backup setup failed. $message',
        child: ToneEmptyState(
          subject: ToneIllustrationSubject.error,
          title: 'Backup setup failed',
          body: message,
          actionLabel: 'Go back',
          onAction: cancel,
        ),
      ),
    );
  }
}

// ── Folder picker (D-48) ──────────────────────────────────────────────────────

class _RepoFolderPicker extends ConsumerWidget {
  const _RepoFolderPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(repositorySetupControllerProvider.notifier);
    final folders = notifier.pendingFolders;
    final repoName = notifier.pendingRepoName;
    final mono = context.mono;

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: 'Choose a folder',
          subtitle: 'A sub-folder "$repoName" will be created here.',
        ),
        const SizedBox(height: 24),
        ToneGroup(
          children: [
            ToneListRow(
              title: 'Root',
              subtitle: repoName,
              onTap: () => notifier.selectFolder(null),
            ),
            for (final folder in folders)
              ToneListRow(
                title: folder.name,
                subtitle: '$repoName inside ${folder.name}',
                onTap: () => notifier.selectFolder(folder.path),
              ),
          ],
        ),
        if (folders.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'No top-level folders found. You can use the root location or create a new folder above.',
            textAlign: TextAlign.center,
            style: context.toneCaption.copyWith(
              fontSize: 12,
              color: mono.faint,
            ),
          ),
        ],
        const SizedBox(height: 24),
        ToneButton(
          label: 'Use this folder',
          expand: true,
          onPressed: () => notifier.selectFolder(null),
        ),
      ],
    );

    final wide = MediaQuery.sizeOf(context).width >= 1200;
    return QuietPage(
      maxWidth: wide ? 1200 : 560,
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 680, child: form),
                const SizedBox(width: 60),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Color.alphaBlend(
                            ToneRole.cloud
                                .accent(Theme.of(context).brightness)
                                .withValues(
                                  alpha:
                                      Theme.of(context).brightness ==
                                          Brightness.dark
                                      ? 0.12
                                      : 0.08,
                                ),
                            mono.surface,
                          ),
                          border: Border.all(color: mono.line),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            ToneIcon(
                              'folder-plus',
                              size: 20,
                              role: ToneRole.cloud,
                              color: ToneRole.cloud.accent(
                                Theme.of(context).brightness,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'The backup folder "$repoName" will be created inside the location you select.',
                                style: context.toneCaption.copyWith(
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        height: 625,
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: mono.surface,
                          border: Border.all(color: mono.line),
                          borderRadius: BorderRadius.circular(ToneRadius.card),
                        ),
                        child: const Center(
                          child: ToneIllustration(
                            ToneIllustrationSubject.connect,
                            size: 380,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : form,
    );
  }
}
