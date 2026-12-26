import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../account/application/workspace_providers.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../permissions/application/ask_for_file_access.dart';
import '../../permissions/application/folder_permissions_controller.dart';
import '../data/backup_location_setup.dart';
import '../data/folder_holds_backup.dart';

// ── Root screen ───────────────────────────────────────────────────────────────

class SetupScreen extends ConsumerStatefulWidget {
  /// Signs this backup's storage in again and closes with the saved row.
  final RepositoryConfig? reconnectRepository;

  /// Called after setup finishes when the screen is hosted as the app's home
  /// route. The root shell uses this to re-check repositories instead of
  /// replacing the home route, which would dispose its background services.
  final VoidCallback? onCompleted;

  /// Opens the local-repository sheet immediately. Used by the quiet welcome
  /// screen's "This Mac" door.
  final bool startLocalSetup;

  const SetupScreen({
    super.key,
    this.reconnectRepository,
    this.onCompleted,
    this.startLocalSetup = false,
  });

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  /// Hands completion back to the host when one is provided. Standalone
  /// pushes (reconnect flows) return to the shell.
  void _completeSetup(NavigatorState navigator) {
    final onCompleted = widget.onCompleted;
    if (onCompleted != null) {
      onCompleted();
      return;
    }
    returnToThreeTabShell(navigator);
  }

  @override
  void initState() {
    super.initState();
    if (!widget.startLocalSetup || widget.reconnectRepository != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_showLocalSheet(isCreate: true));
    });
  }

  /// Every storage but this device is connected on one page.
  void _openConnectScreen({bool connectExisting = false}) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConnectScreen(connectExisting: connectExisting),
        ),
      ),
    );
  }

  Future<void> _showLocalSheet({
    required bool isCreate,
    String? initialPath,
  }) async {
    final hostNavigator = Navigator.of(context);

    await showToneSheet<void>(
      context,
      title: isCreate ? 'Create backup location' : 'Connect backup location',
      showClose: true,
      builder: (sheetContext) {
        return _LocalForm(
          isCreate: isCreate,
          initialPath: initialPath,
          ref: ref,
          onCompleted: () async {
            Navigator.of(sheetContext).pop();
            if (!mounted) {
              return;
            }
            _completeSetup(hostNavigator);
          },
          // The location already holds a backup: swap this sheet for Connect
          // with the same folder filled in.
          onConnectExisting: (path) {
            Navigator.of(sheetContext).pop();
            if (!mounted) {
              return;
            }
            unawaited(_showLocalSheet(isCreate: false, initialPath: path));
          },
          onOtherStorage: () {
            Navigator.of(sheetContext).pop();
            if (mounted) _openConnectScreen(connectExisting: !isCreate);
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final reconnect = widget.reconnectRepository;
    if (reconnect != null) return ConnectScreen(reconnectRepository: reconnect);
    return Scaffold(
      backgroundColor: context.quietCanvas,
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;
    final canCreateLocal = support.isAvailable;
    final inWorkspace = ref.watch(activeSpaceProvider).isNotEmpty;
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    final unavailableBody =
        support.unavailableReason ??
        'Local backups are not available in this version.';

    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: 'Add a backup location',
          onBack: Navigator.of(context).canPop()
              ? () => Navigator.of(context).maybePop()
              : null,
          wideTitleSize: 32,
        ),
        SizedBox(height: wide ? 60 : 25),
        ToneGroup(
          children: [
            // MergeSemantics puts the row's label on the button node, so a
            // screen reader hears one named button instead of a nameless
            // button plus a separate label (F-15). A workspace offers only its
            // own storage, so this device and an existing backup are left out.
            if (!inWorkspace)
              Opacity(
                opacity: canCreateLocal ? 1 : 0.45,
                child: MergeSemantics(
                  child: ToneListRow(
                    title: 'This device',
                    leading: const ToneTile(
                      icon: 'laptop',
                      role: ToneRole.device,
                    ),
                    onTap: canCreateLocal
                        ? () => _showLocalSheet(isCreate: true)
                        : null,
                  ),
                ),
              ),
            MergeSemantics(
              child: ToneListRow(
                title: 'Cloud or remote storage',
                leading: const ToneTile(icon: 'cloud', role: ToneRole.cloud),
                onTap: _openConnectScreen,
              ),
            ),
            if (!inWorkspace)
              MergeSemantics(
                child: ToneListRow(
                  title: 'Connect an existing backup',
                  leading: const ToneTile(icon: 'link', role: ToneRole.cloud),
                  onTap: () => canCreateLocal
                      ? _showLocalSheet(isCreate: false)
                      : _openConnectScreen(connectExisting: true),
                ),
              ),
          ],
        ),
        if (!wide && !canCreateLocal) ...[
          const SizedBox(height: 30),
          ToneEmptyState(
            subject: ToneIllustrationSubject.offline,
            title: 'This device is not available',
            body: unavailableBody,
          ),
        ],
      ],
    );

    if (!wide) return QuietPage(maxWidth: 560, child: left);

    final Widget right = canCreateLocal
        ? Container(
            height: 684,
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
            decoration: BoxDecoration(
              color: context.mono.surface,
              border: Border.all(color: context.mono.line),
              borderRadius: BorderRadius.circular(ToneRadius.card),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const ToneIllustration(
                  ToneIllustrationSubject.first,
                  size: 480,
                ),
                const SizedBox(height: 14),
                Text(
                  'Choose where your backups are kept.',
                  textAlign: TextAlign.center,
                  style: context.toneBody.copyWith(fontSize: 14),
                ),
              ],
            ),
          )
        : Padding(
            padding: const EdgeInsets.only(top: 124),
            child: ToneEmptyState(
              subject: ToneIllustrationSubject.offline,
              title: 'This device is not available',
              body: unavailableBody,
              maxArtWidth: 320,
            ),
          );

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 560, child: left),
          const SizedBox(width: 80),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 92),
              child: right,
            ),
          ),
        ],
      ),
    );
  }
}

// ── This device ──────────────────────────────────────────────────────────────

class _LocalForm extends StatefulWidget {
  final bool isCreate;
  final String? initialPath;
  final WidgetRef ref;
  final Future<void> Function() onCompleted;
  final ValueChanged<String> onConnectExisting;
  final VoidCallback onOtherStorage;

  const _LocalForm({
    required this.isCreate,
    this.initialPath,
    required this.ref,
    required this.onCompleted,
    required this.onConnectExisting,
    required this.onOtherStorage,
  });

  @override
  State<_LocalForm> createState() => _LocalFormState();
}

class _LocalFormState extends State<_LocalForm> {
  final _pathCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  String? _formError;
  bool _isLoading = false;
  bool _obscurePwd = true;
  // Connecting an existing backup takes its password or its recovery key.
  bool _connectWithRecoveryKey = false;
  bool _holdsBackup = false;
  int _pathCheck = 0;

  @override
  void initState() {
    super.initState();
    _pathCtrl.text = widget.initialPath ?? '';
    _pathCtrl.addListener(() => unawaited(_checkHoldsBackup()));
  }

  /// A chosen folder that already holds a backup offers
  /// Connect instead of Create. The newest check wins over slower ones.
  Future<void> _checkHoldsBackup() async {
    final check = ++_pathCheck;
    final path = _pathCtrl.text.trim();
    final holds =
        widget.isCreate && path.isNotEmpty && await folderHoldsBackup(path);
    if (!mounted || check != _pathCheck || holds == _holdsBackup) return;
    setState(() => _holdsBackup = holds);
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ToneSectionLabel('Storage'),
        ToneSelectField<String>(
          value: 'local',
          options: const [
            ToneSelectOption(value: 'local', label: 'This device'),
            ToneSelectOption(value: 'cloud', label: 'Cloud or remote storage'),
          ],
          onChanged: _isLoading
              ? null
              : (value) {
                  if (value == 'cloud') widget.onOtherStorage();
                },
        ),
        SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 16 : 20),
        _field(
          ctrl: _pathCtrl,
          label: 'Backup folder',
          hint: 'Choose a folder',
          onPickFolder: support.supportsFolderPicker ? _pickRepoFolder : null,
        ),
        if (widget.isCreate) ...[
          const SizedBox(height: 8),
          if (_holdsBackup)
            const ToneBanner(
              key: ValueKey('setup-folder-holds-backup'),
              role: ToneRole.rose,
              title: 'This folder already holds a backup',
              body: 'Connect it with its password or recovery key, or choose an empty folder.',
            )
          else
            Text(
              'A new encrypted folder will be created here.',
              style: context.toneBody.copyWith(fontSize: 12.5),
            ),
        ],
        const SizedBox(height: 24),
        const ToneSectionLabel('Security'),
        if (widget.isCreate)
          Text(
            'Syncter creates a random encryption key for this backup and '
            'keeps it in your vault.',
            style: context.toneBody,
          )
        else ...[
          _field(
            ctrl: _passwordCtrl,
            label: _connectWithRecoveryKey
                ? 'Recovery key'
                : 'Existing backup password',
            hint: _connectWithRecoveryKey
                ? 'The recovery key saved for this backup'
                : 'Password that protects this backup',
            obscure: !_connectWithRecoveryKey && _obscurePwd,
            onToggleObscure: _connectWithRecoveryKey
                ? null
                : () => setState(() => _obscurePwd = !_obscurePwd),
            helper:
                'The key this backup already uses. Syncter keeps it in your '
                'vault.',
          ),
          ToneLink(
            label: _connectWithRecoveryKey
                ? 'Use the backup password instead'
                : 'Use a recovery key instead',
            onTap: _isLoading
                ? null
                : () => setState(() {
                    _connectWithRecoveryKey = !_connectWithRecoveryKey;
                    _passwordCtrl.clear();
                  }),
          ),
        ],
        if (_formError != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _formError!,
              key: const ValueKey('setup-form-error'),
              style: context.toneBody.copyWith(
                fontSize: 13,
                color: ToneRole.rose.accent(Theme.of(context).brightness),
              ),
            ),
          ),
        ],
        SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 16 : 20),
        ToneButton(
          label: _holdsBackup
              ? 'Connect existing backup'
              : widget.isCreate
              ? 'Create'
              : 'Connect',
          onPressed: _holdsBackup
              ? () => widget.onConnectExisting(_pathCtrl.text.trim())
              : _submit,
          loading: _isLoading,
          expand: true,
        ),
      ],
    );
  }

  Widget _field({
    required TextEditingController ctrl,
    required String label,
    required String hint,
    String? helper,
    bool obscure = false,
    VoidCallback? onToggleObscure,
    VoidCallback? onPickFolder,
  }) {
    final mono = context.mono;
    return ToneField(
      controller: ctrl,
      label: label,
      hint: hint,
      note: helper,
      obscureText: obscure,
      enabled: !_isLoading,
      trailing: onPickFolder != null
          ? IconButton(
              tooltip: 'Choose folder',
              onPressed: _isLoading ? null : onPickFolder,
              icon: QuietGlyph('folder', size: 16, color: mono.muted),
            )
          : onToggleObscure != null
          ? ToneEyeButton(
              obscured: obscure,
              onPressed: _isLoading ? null : onToggleObscure,
            )
          : null,
    );
  }

  Future<void> _pickRepoFolder() async {
    final allowed = await askForFileAccess(widget.ref);
    if (!mounted) return;
    if (!allowed) return _fail(fileAccessStillOffCopy().message);
    setState(() => _formError = null);
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final String? dir;
    if (ios) {
      dir =
          (await widget.ref
                  .read(folderPermissionsControllerProvider.notifier)
                  .pickFolder())
              ?.path;
    } else {
      dir = await FilePicker.getDirectoryPath(
        dialogTitle: 'Select backup folder',
      );
    }
    final folder = dir;
    if (folder != null && mounted) {
      setState(() => _pathCtrl.text = folder);
      if (!ios) {
        unawaited(
          widget.ref
              .read(folderPermissionsControllerProvider.notifier)
              .remember(folder),
        );
      }
    }
  }

  /// Validation and failure messages render inside the sheet: a SnackBar
  /// would land on the page behind the full-height sheet and never be seen.
  void _fail(String message) => setState(() => _formError = message);

  Future<void> _submit() async {
    setState(() => _formError = null);
    final path = _pathCtrl.text.trim();
    // A password counts with its spaces; a recovery key has none.
    final secret = _connectWithRecoveryKey
        ? _passwordCtrl.text.trim()
        : _passwordCtrl.text;

    if (path.isEmpty) {
      _fail('Choose a backup location.');
      return;
    }
    if (!widget.isCreate && secret.trim().isEmpty) {
      _fail(
        _connectWithRecoveryKey
            ? 'Enter the recovery key for this backup.'
            : 'Enter the password that protects this backup.',
      );
      return;
    }

    setState(() => _isLoading = true);

    final folderName = friendlyFolderName(path);
    final backup = RepositoryConfig(
      id: const Uuid().v4(),
      name: folderName.isEmpty ? path : folderName,
      path: path,
      remoteName: 'local',
    );
    try {
      final repository = widget.ref.read(ffiRepositoryProvider);
      final configs = widget.ref.read(repositoryConfigServiceProvider);
      final container = ProviderScope.containerOf(context);
      final RepositoryConfig saved;
      if (widget.isCreate) {
        await createBackupAt(
          repository: repository,
          backup: backup,
          storageName: '',
        );
        saved = backup;
      } else {
        saved = await connectBackupAt(
          repository: repository,
          configs: configs,
          backup: backup,
          secret: secret,
          secretIsRecoveryKey: _connectWithRecoveryKey,
          storageName: '',
        );
      }
      await configs.addRepository(saved);
      container.invalidate(repositoriesProvider);
      if (mounted) await widget.onCompleted();
    } catch (e) {
      debugPrint('[SetupScreen] local setup failed: $e');
      if (!mounted) return;
      setState(() => _isLoading = false);
      final code = e is FfiException ? e.code : null;
      if (code == 'REPOSITORY_EXISTS') {
        setState(() => _holdsBackup = true);
        return;
      }
      _fail(
        code == 'VAULT_NOT_OPEN'
            ? 'Open your vault before saving this backup location.'
            : e is FfiException && e.isWrongPassword
            ? _connectWithRecoveryKey
                  ? 'This recovery key does not open the backup. Check it and try again.'
                  : 'Wrong password — please check and try again'
            : widget.isCreate
            ? 'Could not create the backup location. Check the details and try again.'
            : 'Could not connect to that backup location. Check the details and try again.',
      );
    }
  }
}
