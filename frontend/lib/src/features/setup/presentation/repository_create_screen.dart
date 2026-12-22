import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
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
import '../../activity/application/activity_jobs.dart';
import '../../activity/application/inline_jobs.dart';
import '../../connections/domain/connection.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../application/repository_setup_controller.dart';

const _securityNoteCreate =
    'Syncter creates a random encryption key for this backup and keeps it in '
    'your vault.';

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
  // Create found a backup at the folder: the rose note sits above Connect.
  bool _holdsBackup = false;
  bool _obscurePassword = true;
  // Connecting an existing backup takes its password or its recovery key.
  bool _usesRecoveryKey = false;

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
    final activeJobs = ref.watch(activityJobsProvider);
    final inlineJobIds = <String>[
      for (final job in activeJobs)
        if (job.id == creatingBackupLocationJobId) job.id,
    ];

    return InlineJobRegistration(
      jobIds: inlineJobIds,
      child: Scaffold(
        backgroundColor: context.mono.canvas,
        body: SafeArea(
          child: setupState.error != null
              ? _SetupErrorView(
                  error: setupState.error!,
                  connectionName: widget.connection.displayName,
                )
              : status.step == RepoSetupStep.selectFolder
              ? const _RepoFolderPicker()
              : status.step == RepoSetupStep.done
              ? _SetupDoneView(
                  status: status,
                  connectionName: widget.connection.displayName,
                )
              : status.step != RepoSetupStep.idle
              ? _SetupProgressView(
                  status: status,
                  connectionName: widget.connection.displayName,
                )
              : _buildBody(context),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final provider = widget.connection.provider;
    final isOAuth =
        provider == 'google' || provider == 'onedrive' || provider == 'dropbox';
    final pathLabel = isOAuth ? 'Folder name' : 'Backup folder';
    final wide = MediaQuery.sizeOf(context).width >= 1200;

    final header = TonePushedHeader(
      title: 'Create backup location',
      subtitle: 'Connected to ${widget.connection.displayName}',
      onBack: () => Navigator.of(context).maybePop(),
      wideTitleSize: 32,
    );
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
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
          if (_holdsBackup) ...[
            const ToneBanner(
              key: ValueKey('create-folder-holds-backup'),
              role: ToneRole.rose,
              title: 'This folder already holds a backup',
              body: 'Connect it with its password or recovery key, or choose an empty folder.',
            ),
            const SizedBox(height: 16),
          ],
          ToneField(
            controller: _passwordCtrl,
            fieldKey: AppTestKeys.repositoryPassword,
            label: _usesRecoveryKey
                ? 'Recovery key'
                : 'Existing backup password',
            hint: _usesRecoveryKey
                ? 'The recovery key saved for this backup'
                : 'Password that protects this backup',
            note: 'Entered once. Syncter keeps the key in your vault.',
            obscureText: !_usesRecoveryKey && _obscurePassword,
            enabled: !_isLoading,
            textInputAction: TextInputAction.done,
            trailing: _usesRecoveryKey
                ? null
                : ToneEyeButton(
                    obscured: _obscurePassword,
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
          ),
          const SizedBox(height: 8),
          ToneLink(
            label: _usesRecoveryKey
                ? 'Use the backup password instead'
                : 'Use a recovery key instead',
            onTap: _isLoading
                ? null
                : () => setState(() {
                    _usesRecoveryKey = !_usesRecoveryKey;
                    _passwordCtrl.clear();
                  }),
          ),
          SizedBox(height: wide ? 32 : 29),
          ToneButton(
            key: AppTestKeys.repositoryCreate,
            label: 'Connect existing backup',
            loading: _isLoading,
            expand: true,
            onPressed: _onConnectExisting,
          ),
          SizedBox(height: wide ? 12 : 10),
          Center(
            child: ToneLink(
              key: AppTestKeys.repositoryConnect,
              label: 'Create a new backup instead',
              muted: true,
              centered: true,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              onTap: _isLoading
                  ? null
                  : () => setState(() {
                      _connectingExisting = !_connectingExisting;

                      _holdsBackup = false;
                      _passwordCtrl.clear();
                    }),
            ),
          ),
        ] else ...[
          if (!wide)
            Text(
              _securityNoteCreate,
              style: context.toneBody.copyWith(
                fontSize: 12.5,
                height: 17 / 12.5,
              ),
            ),
          SizedBox(height: wide ? 16 : 32),
          ToneButton(
            key: AppTestKeys.repositoryCreate,
            label: 'Create backup',
            loading: _isLoading,
            expand: true,
            onPressed: _onCreateNew,
          ),
          SizedBox(height: wide ? 12 : 10),
          Center(
            child: ToneLink(
              key: AppTestKeys.repositoryConnect,
              label: 'Connect an existing backup',
              muted: true,
              centered: true,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              onTap: _isLoading
                  ? null
                  : () => setState(() {
                      _connectingExisting = !_connectingExisting;

                      _holdsBackup = false;
                      _passwordCtrl.clear();
                    }),
            ),
          ),
        ],
      ],
    );

    if (!wide) {
      return QuietPage(
        maxWidth: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [header, const SizedBox(height: 21), form],
        ),
      );
    }
    return QuietPage(
      maxWidth: 1200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 600, child: header),
          const SizedBox(height: 32),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 600, child: form),
              const SizedBox(width: 40),
              const Expanded(child: _SecurityArtCard()),
            ],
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
      showToneToast(
        context,
        message: 'A backup folder is required',
        type: ToneToastType.warning,
      );
      return;
    }

    // A new backup's key is made by the engine; only an existing backup
    // takes a password the person types.
    final String? typedPassword;
    if (isCreate) {
      typedPassword = null;
    } else {
      final password = _passwordCtrl.text.trim();
      if (password.isEmpty) {
        showToneToast(
          context,
          message: _usesRecoveryKey
              ? 'The recovery key for this backup is required'
              : 'The existing backup password is required',
          type: ToneToastType.warning,
        );
        return;
      }
      typedPassword = password;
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
        await notifier.setup(connection: connection, path: path);
      } else {
        await notifier.createFromConnection(
          connection: connection,
          path: path,
          password: typedPassword,
          connectExisting: !isCreate,
          usesRecoveryKey: _usesRecoveryKey,
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      // The location already holds a backup: switch to Connect with the
      // folder kept and say so. No toast.
      if (isCreate &&
          error is FfiException &&
          error.code == 'REPOSITORY_EXISTS') {
        setState(() {
          _connectingExisting = true;
          _holdsBackup = true;
        });
        return;
      }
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
    final total = status.totalStages > 0 ? status.totalStages : 6;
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
        ToneStepDots(count: total, active: active, role: ToneRole.cloud),
        if (!wide) ...[
          const SizedBox(height: 32),
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.first, size: 240),
          ),
          const SizedBox(height: 26),
        ] else
          const SizedBox(height: 52),
        Text(
          status.title,
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: wide
              ? context.toneCardTitle.copyWith(fontSize: 24)
              : context.toneSheetTitle,
        ),
        SizedBox(height: wide ? 12 : 6),
        Text(
          status.detail,
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: context.toneBody,
        ),
        SizedBox(height: wide ? 36 : 40),
        ToneProgressBar(value: fraction.clamp(0.0, 1.0), role: ToneRole.cloud),
        if (wide) ...[
          const SizedBox(height: 14),
          ExcludeSemantics(
            child: Text(
              'Step $current of $total',
              style: context.toneCaption.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        SizedBox(height: wide ? 28 : 34),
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
            child: SizedBox(
              width: 160,
              child: ToneButton(
                label: 'Cancel',
                kind: ToneButtonKind.quiet,
                expand: true,
                onPressed: cancel,
              ),
            ),
          ),
      ],
    );

    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 40,
        child: AccessibleStatus(
          message: '${status.title}. ${status.detail}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 600,
                child: TonePushedHeader(
                  title: 'Create backup location',
                  subtitle: 'Connected to $connectionName',
                  onBack: cancel,
                  wideTitleSize: 32,
                ),
              ),
              const SizedBox(height: 32),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 600, child: content),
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
            ],
          ),
        ),
      );
    }

    return QuietPage(
      maxWidth: 560,
      vertical: 0,
      child: Padding(
        padding: const EdgeInsets.only(top: 158),
        child: AccessibleStatus(
          message: '${status.title}. ${status.detail}',
          child: content,
        ),
      ),
    );
  }
}

class _SetupDoneView extends StatelessWidget {
  final RepoSetupProgressState status;
  final String connectionName;

  const _SetupDoneView({required this.status, required this.connectionName});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    final empty = ToneEmptyState(
      subject: ToneIllustrationSubject.done,
      title: status.title,
      body: status.detail,
      maxArtWidth: wide ? 320 : 220,
    );
    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 40,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TonePushedHeader(
              title: 'Create backup location',
              subtitle: 'Connected to $connectionName',
              onBack: () => Navigator.of(context).maybePop(),
              wideTitleSize: 32,
            ),
            const SizedBox(height: 156),
            empty,
          ],
        ),
      );
    }
    return QuietPage(
      maxWidth: 560,
      vertical: 0,
      child: Padding(padding: const EdgeInsets.only(top: 238), child: empty),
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
        vertical: 40,
        child: AccessibleStatus(
          message: 'Backup setup failed. $message',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TonePushedHeader(
                title: 'Create backup location',
                subtitle: 'Connected to $connectionName',
                onBack: cancel,
                wideTitleSize: 32,
              ),
              const SizedBox(height: 156),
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
      vertical: 0,
      child: Padding(
        padding: const EdgeInsets.only(top: 218),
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
      ),
    );
  }
}

// ── Folder picker ──────────────────────────────────────────────────────

class _RepoFolderPicker extends ConsumerWidget {
  const _RepoFolderPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(repositorySetupControllerProvider.notifier);
    final folders = notifier.pendingFolders;
    final repoName = notifier.pendingRepoName;
    final mono = context.mono;

    final header = TonePushedHeader(
      title: 'Choose a folder',
      subtitle: 'A sub-folder "$repoName" will be created here.',
      onBack: notifier.cancel,
      wideTitleSize: 32,
    );
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ToneGroup(
          children: [
            ToneListRow(
              title: 'Root',
              subtitle: repoName,
              minHeight: MediaQuery.sizeOf(context).width >= 1200 ? 72 : 64,
              onTap: () => notifier.selectFolder(null),
            ),
            for (final folder in folders)
              ToneListRow(
                title: folder.name,
                subtitle: '$repoName inside ${folder.name}',
                minHeight: MediaQuery.sizeOf(context).width >= 1200 ? 72 : 64,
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
        SizedBox(height: MediaQuery.sizeOf(context).width >= 1200 ? 32 : 28),
        ToneButton(
          label: 'Use this folder',
          expand: true,
          onPressed: () => notifier.selectFolder(null),
        ),
      ],
    );

    final wide = MediaQuery.sizeOf(context).width >= 1200;
    if (!wide) {
      return QuietPage(
        maxWidth: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [header, const SizedBox(height: 21), form],
        ),
      );
    }
    return QuietPage(
      maxWidth: 1200,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 600, child: header),
          const SizedBox(height: 32),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 600, child: form),
              const SizedBox(width: 40),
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
          ),
        ],
      ),
    );
  }
}
