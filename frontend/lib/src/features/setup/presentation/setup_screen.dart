import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/folder_access.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../application/oauth_controller.dart';

// ── Root screen ───────────────────────────────────────────────────────────────

class SetupScreen extends ConsumerStatefulWidget {
  final RepositoryConfig? reconnectRepository;
  final String? reconnectPassword;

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
    this.reconnectPassword,
    this.onCompleted,
    this.startLocalSetup = false,
  });

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  bool _handledOAuthCompletion = false;
  bool _startedReconnect = false;

  /// Hands completion back to the host when one is provided. Standalone
  /// pushes (reconnect flows) return to the shell.
  void _completeSetup(NavigatorState navigator) {
    ref.invalidate(repositoriesProvider);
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
    final reconnectRepository = widget.reconnectRepository;
    if (reconnectRepository == null) {
      if (widget.startLocalSetup) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(
            _showManualSetupSheet(isCreate: true, presetBackend: 'local'),
          );
        });
      }
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startedReconnect) {
        return;
      }
      _startedReconnect = true;
      unawaited(
        ref
            .read(oAuthControllerProvider.notifier)
            .startReconnect(
              repository: reconnectRepository,
              password:
                  widget.reconnectPassword ?? reconnectRepository.password,
            ),
      );
    });
  }

  Future<void> _showManualSetupSheet({
    required bool isCreate,
    String? presetBackend,
  }) async {
    final hostNavigator = Navigator.of(context);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return _ManualSetupSheet(
          isCreate: isCreate,
          presetBackend: presetBackend,
          ref: ref,
          onDone: () => Navigator.of(sheetContext).pop(),
          onCompleted: () async {
            Navigator.of(sheetContext).pop();
            if (!mounted) {
              return;
            }
            _completeSetup(hostNavigator);
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    ref.listen<AsyncValue<OAuthProgressState>>(oAuthControllerProvider, (
      previous,
      next,
    ) {
      final step = next.value?.step ?? OAuthStep.idle;

      if (step != OAuthStep.done) {
        _handledOAuthCompletion = false;
        return;
      }
      if (_handledOAuthCompletion) {
        return;
      }
      _handledOAuthCompletion = true;
      // Stay on the navigator this screen was pushed into: setup runs either
      // full-screen or inside a tab.
      final navigator = Navigator.of(context);

      Future.delayed(
        reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
        () {
          if (!mounted) {
            return;
          }
          ref.read(oAuthControllerProvider.notifier).cancel();
          final reconnectRepository = widget.reconnectRepository;
          if (reconnectRepository != null) {
            final repositoryConfigService = ref.read(
              repositoryConfigServiceProvider,
            );
            Future<void>(() async {
              final updated =
                  await repositoryConfigService.getRepository(
                    reconnectRepository.id,
                  ) ??
                  reconnectRepository;
              if (!mounted) {
                return;
              }
              navigator.pop(updated);
            });
            return;
          }
          _completeSetup(navigator);
        },
      );
    });

    final AsyncValue<OAuthProgressState> oauthState = ref.watch(
      oAuthControllerProvider,
    );
    final OAuthProgressState status =
        oauthState.value ?? const OAuthProgressState.idle();
    final step = status.step;
    final modalActive = step != OAuthStep.idle || oauthState.hasError;

    return Scaffold(
      backgroundColor: context.quietCanvas,
      body: Stack(
        children: [
          ModalBackground(modalActive: modalActive, child: _buildBody(context)),
          if (modalActive)
            Positioned.fill(
              child: AccessibleModal(
                label: 'Cloud connection setup',
                child: _OAuthOverlay(status: status, error: oauthState.error),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;
    final canCreateLocal = support.isAvailable;

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Add a backup location',
            onBack: Navigator.of(context).canPop()
                ? () => Navigator.of(context).maybePop()
                : null,
          ),
          const SizedBox(height: 36),
          Opacity(
            opacity: canCreateLocal ? 1 : 0.45,
            child: QuietRow(
              title: 'This device',
              leading: const RoleIcon(QuietRole.device),
              onTap: canCreateLocal
                  ? () => _showManualSetupSheet(
                      isCreate: true,
                      presetBackend: 'local',
                    )
                  : null,
            ),
          ),
          QuietRow(
            title: 'Cloud or remote storage',
            leading: const RoleIcon(QuietRole.cloud),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
            ),
          ),
          QuietRow(
            title: 'Connect an existing backup',
            leading: const RoleIcon(QuietRole.cloud),
            onTap: () => _showManualSetupSheet(isCreate: false),
          ),
          if (!canCreateLocal) ...[
            const SizedBox(height: 20),
            QuietEmptyState(
              title: 'This device is not available',
              body:
                  support.unavailableReason ??
                  'Local backups are not available in this version.',
            ),
          ],
        ],
      ),
    );
  }
}

class _ManualSetupSheet extends StatelessWidget {
  final bool isCreate;
  final String? presetBackend;
  final WidgetRef ref;
  final VoidCallback onDone;
  final Future<void> Function() onCompleted;

  const _ManualSetupSheet({
    required this.isCreate,
    required this.presetBackend,
    required this.ref,
    required this.onDone,
    required this.onCompleted,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final title = isCreate
        ? 'Create backup location'
        : 'Connect backup location';

    return AnimatedPadding(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: FractionallySizedBox(
        heightFactor: 0.98,
        child: Container(
          decoration: BoxDecoration(
            color: context.quietCanvas,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: context.quietHair,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: context.quietTitle.copyWith(fontSize: 18),
                      ),
                    ),
                    QuietLink(label: 'Close', onTap: onDone),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                  child: _ManualForm(
                    isCreate: isCreate,
                    presetBackend: presetBackend,
                    ref: ref,
                    onCompleted: onCompleted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Manual form ───────────────────────────────────────────────────────────────

class _ManualForm extends StatefulWidget {
  final bool isCreate;
  final String? presetBackend;
  final WidgetRef ref;
  final Future<void> Function()? onCompleted;

  const _ManualForm({
    required this.isCreate,
    this.presetBackend,
    required this.ref,
    this.onCompleted,
  });

  @override
  State<_ManualForm> createState() => _ManualFormState();
}

class _ManualFormState extends State<_ManualForm> {
  final _pathCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _remoteCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _backendPasswordCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  String _repoType =
      RepositoryCapabilities.localRepositoryCreationSupport.isAvailable
      ? 'local'
      : 's3';
  String _webdavVendor = 'other';
  String? _formError;
  bool _isLoading = false;
  bool _obscurePwd = true;
  bool _obscureBackendPwd = true;

  @override
  void initState() {
    super.initState();
    final presetBackend = widget.presetBackend;
    if (presetBackend != null && presetBackend.isNotEmpty) {
      _repoType = presetBackend;
      _applyRepoTypeDefaults(presetBackend);
    }
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passwordCtrl.dispose();
    _remoteCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _backendPasswordCtrl.dispose();
    _domainCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _setRepoType(String value) {
    setState(() {
      _repoType = value;
      _applyRepoTypeDefaults(value);
    });
  }

  void _applyRepoTypeDefaults(String value) {
    if (value == 'sftp' && _portCtrl.text.trim().isEmpty) {
      _portCtrl.text = '22';
    } else if (value == 'smb' && _portCtrl.text.trim().isEmpty) {
      _portCtrl.text = '445';
    }

    if (value != 'webdav') {
      _webdavVendor = 'other';
    }

    if (value != 'local' && _remoteCtrl.text.trim().isEmpty) {
      _remoteCtrl.text = switch (value) {
        'b2' => 'b2remote',
        'sftp' => 'sftpremote',
        'smb' => 'smbremote',
        'webdav' => 'webdavremote',
        _ => 's3remote',
      };
    }
  }

  String get _pathLabel {
    if (_repoType == 'local') return 'Backup folder';
    if (_repoType == 'sftp') return 'Remote path';
    if (_repoType == 'smb') return 'Share / path';
    if (_repoType == 'webdav') return 'Remote folder';
    return 'Bucket / path';
  }

  String get _pathHint {
    if (_repoType == 'local') return 'Choose a folder';
    if (_repoType == 'sftp') return '/srv/backups/restic';
    if (_repoType == 'smb') return 'teamshare/restic-backups';
    if (_repoType == 'webdav') return 'restic-backups';
    return 'mybucket/restic-backups';
  }

  String? get _pathHelper {
    if (_repoType == 'local') {
      return RepositoryCapabilities
          .localRepositoryCreationSupport
          .localPathHelper;
    }
    if (_repoType == 'sftp') {
      return 'Use an absolute path or a path relative to the SSH user\'s home directory.';
    }
    if (_repoType == 'smb') {
      return 'Start with the SMB share name, for example teamshare/restic-backups.';
    }
    if (_repoType == 'webdav') {
      return 'Folder path inside the WebDAV endpoint URL.';
    }
    if (_repoType == 's3' || _repoType == 'b2') {
      return 'Bucket name followed by an optional folder path.';
    }
    return null;
  }

  String _normalizedPort(String fallback) {
    final parsed = int.tryParse(_portCtrl.text.trim());
    return (parsed ?? int.parse(fallback)).toString();
  }

  String? _validateBackendFields() {
    if (_repoType == 'sftp' || _repoType == 'smb') {
      if (_hostCtrl.text.trim().isEmpty ||
          _userCtrl.text.trim().isEmpty ||
          _backendPasswordCtrl.text.isEmpty) {
        return _repoType == 'sftp'
            ? 'Host, username, and connection password are required for SFTP'
            : 'Host, username, and connection password are required for SMB';
      }
    }

    if (_repoType == 'webdav') {
      if (_urlCtrl.text.trim().isEmpty ||
          _userCtrl.text.trim().isEmpty ||
          _backendPasswordCtrl.text.isEmpty) {
        return 'URL, username, and connection password are required for WebDAV';
      }
    }

    return null;
  }

  Map<String, String>? _buildInlineRcloneConfig() {
    if (_repoType == 'sftp') {
      return {
        'type': 'sftp',
        'host': _hostCtrl.text.trim(),
        'user': _userCtrl.text.trim(),
        'port': _normalizedPort('22'),
        'pass': _backendPasswordCtrl.text,
        'shell_type': 'none',
        'disable_hashcheck': 'true',
      };
    }

    if (_repoType == 'smb') {
      return {
        'type': 'smb',
        'host': _hostCtrl.text.trim(),
        'user': _userCtrl.text.trim(),
        'port': _normalizedPort('445'),
        'pass': _backendPasswordCtrl.text,
        if (_domainCtrl.text.trim().isNotEmpty)
          'domain': _domainCtrl.text.trim(),
      };
    }

    if (_repoType == 'webdav') {
      return {
        'type': 'webdav',
        'url': _urlCtrl.text.trim(),
        'vendor': _webdavVendor,
        'user': _userCtrl.text.trim(),
        'pass': _backendPasswordCtrl.text,
      };
    }

    return null;
  }

  String _repositoryName(String effectiveRemote, String path) {
    if (_repoType == 'local') {
      final name = friendlyFolderName(path);
      if (name.isNotEmpty) return name;
    }
    final segments = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    return segments.isNotEmpty ? segments.last : effectiveRemote;
  }

  @override
  Widget build(BuildContext context) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;
    final canCreateLocalRepository = support.isAvailable;
    final backendItems = [
      if (canCreateLocalRepository)
        const DropdownMenuItem(value: 'local', child: Text('This device')),
      const DropdownMenuItem(
        value: 's3',
        child: Text('S3 / compatible object storage'),
      ),
      const DropdownMenuItem(value: 'b2', child: Text('Backblaze B2')),
      const DropdownMenuItem(value: 'sftp', child: Text('SFTP')),
      const DropdownMenuItem(value: 'smb', child: Text('SMB / CIFS')),
      const DropdownMenuItem(value: 'webdav', child: Text('WebDAV')),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QuietSectionLabel('Storage'),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: _repoType,
          isExpanded: true,
          decoration: const InputDecoration(),
          items: backendItems,
          onChanged: _isLoading
              ? null
              : (value) {
                  if (value != null) {
                    _setRepoType(value);
                  }
                },
        ),
        if (_repoType != 'local') ...[
          const SizedBox(height: 20),
          _field(
            ctrl: _remoteCtrl,
            label: 'Connection name',
            hint: 'e.g. myb2backup',
            helper: 'Used by rclone to identify this storage.',
          ),
        ],
        if (_repoType == 'sftp' ||
            _repoType == 'smb' ||
            _repoType == 'webdav') ...[
          const SizedBox(height: 24),
          const QuietSectionLabel('Connection'),
          const SizedBox(height: 10),
          if (_repoType == 'sftp' || _repoType == 'smb') ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: _field(
                    ctrl: _hostCtrl,
                    label: _repoType == 'sftp' ? 'SSH host' : 'SMB host',
                    hint: 'example.com',
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _field(
                    ctrl: _portCtrl,
                    label: 'Port',
                    hint: _repoType == 'sftp' ? '22' : '445',
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    ctrl: _userCtrl,
                    label: _repoType == 'sftp'
                        ? 'SSH username'
                        : 'SMB username',
                    hint: 'backup-user',
                  ),
                ),
                if (_repoType == 'smb') ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _field(
                      ctrl: _domainCtrl,
                      label: 'Domain',
                      hint: 'WORKGROUP',
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            _field(
              ctrl: _backendPasswordCtrl,
              label: 'Connection password',
              hint: 'Password used by the remote server',
              obscure: _obscureBackendPwd,
              onToggleObscure: () =>
                  setState(() => _obscureBackendPwd = !_obscureBackendPwd),
              helper: _repoType == 'sftp'
                  ? 'Configured for password authentication with shell access disabled.'
                  : 'Use the account password for the target SMB share.',
            ),
          ] else ...[
            _field(
              ctrl: _urlCtrl,
              label: 'WebDAV URL',
              hint: 'https://example.com/remote.php/webdav/',
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 16),
            _labelled(
              'WebDAV vendor',
              DropdownButtonFormField<String>(
                initialValue: _webdavVendor,
                isExpanded: true,
                decoration: const InputDecoration(),
                items: const [
                  DropdownMenuItem(
                    value: 'other',
                    child: Text('Other / generic'),
                  ),
                  DropdownMenuItem(
                    value: 'nextcloud',
                    child: Text('Nextcloud'),
                  ),
                  DropdownMenuItem(value: 'owncloud', child: Text('ownCloud')),
                  DropdownMenuItem(
                    value: 'fastmail',
                    child: Text('Fastmail Files'),
                  ),
                  DropdownMenuItem(
                    value: 'sharepoint',
                    child: Text('SharePoint Online'),
                  ),
                  DropdownMenuItem(
                    value: 'sharepoint-ntlm',
                    child: Text('SharePoint NTLM'),
                  ),
                  DropdownMenuItem(
                    value: 'rclone',
                    child: Text('rclone WebDAV server'),
                  ),
                ],
                onChanged: _isLoading
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _webdavVendor = value);
                        }
                      },
              ),
            ),
            const SizedBox(height: 16),
            _field(
              ctrl: _userCtrl,
              label: 'WebDAV username',
              hint: _webdavVendor == 'sharepoint-ntlm'
                  ? 'DOMAIN\\username'
                  : 'username',
            ),
            const SizedBox(height: 16),
            _field(
              ctrl: _backendPasswordCtrl,
              label: 'WebDAV password',
              hint: 'Password for the WebDAV account',
              obscure: _obscureBackendPwd,
              onToggleObscure: () =>
                  setState(() => _obscureBackendPwd = !_obscureBackendPwd),
            ),
          ],
        ],
        const SizedBox(height: 24),
        _field(
          ctrl: _pathCtrl,
          label: _pathLabel,
          hint: _pathHint,
          helper: _pathHelper,
          onPickFolder:
              _repoType == 'local' &&
                  canCreateLocalRepository &&
                  support.supportsFolderPicker
              ? _pickRepoFolder
              : null,
        ),
        if (widget.isCreate &&
            _repoType == 'local' &&
            canCreateLocalRepository) ...[
          const SizedBox(height: 8),
          Text(
            'A new encrypted folder will be created here.',
            style: context.quietHint,
          ),
        ],
        const SizedBox(height: 24),
        const QuietSectionLabel('Security'),
        const SizedBox(height: 10),
        if (widget.isCreate)
          Text(
            'Syncter creates a random encryption key for this backup and '
            'keeps it safe with your Syncter password.',
            style: context.quietHint,
          )
        else
          _field(
            ctrl: _passwordCtrl,
            label: 'Existing backup password',
            hint: 'Password that protects this backup',
            obscure: _obscurePwd,
            onToggleObscure: () => setState(() => _obscurePwd = !_obscurePwd),
            helper:
                'The key this backup already uses. Syncter keeps it safe '
                'with your Syncter password.',
          ),
        const SizedBox(height: 28),
        if (_formError != null) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              _formError!,
              key: const ValueKey('setup-form-error'),
              style: context.quietBodySm.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        QuietPrimaryButton(
          label: widget.isCreate ? 'Create' : 'Connect',
          onPressed: _submit,
          busy: _isLoading,
        ),
      ],
    );
  }

  Widget _labelled(String label, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [QuietFieldLabel(label), const SizedBox(height: 8), child],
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
    TextInputType? keyboardType,
  }) {
    final quiet = context;
    return _labelled(
      label,
      TextField(
        controller: ctrl,
        obscureText: obscure,
        keyboardType: keyboardType,
        decoration: InputDecoration(
          hintText: hint,
          helperText: helper,
          helperMaxLines: 2,
          suffixIcon: onPickFolder != null
              ? IconButton(
                  tooltip: 'Choose folder',
                  onPressed: onPickFolder,
                  icon: QuietGlyph('folder', size: 16, color: quiet.quietMuted),
                )
              : onToggleObscure != null
              ? IconButton(
                  tooltip: obscure ? 'Show password' : 'Hide password',
                  onPressed: onToggleObscure,
                  icon: QuietGlyph('eye', size: 16, color: quiet.quietMuted),
                )
              : null,
        ),
      ),
    );
  }

  Future<void> _pickRepoFolder() async {
    final dir = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select backup folder',
    );
    if (dir != null && mounted) {
      setState(() => _pathCtrl.text = dir);
      unawaited(widget.ref.read(folderAccessServiceProvider).remember(dir));
    }
  }

  /// Validation and failure messages render inside the sheet: a SnackBar
  /// would land on the page behind the full-height sheet and never be seen.
  void _fail(String message) => setState(() => _formError = message);

  Future<void> _submit() async {
    setState(() => _formError = null);
    final path = _pathCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final remoteName = _remoteCtrl.text.trim();

    if (_repoType == 'local' &&
        !RepositoryCapabilities.canCreateLocalRepository) {
      _fail(RepositoryCapabilities.localRepositoryCreationUnavailableReason);
      return;
    }

    if (path.isEmpty) {
      _fail('Choose a backup location.');
      return;
    }
    if (!widget.isCreate && password.isEmpty) {
      _fail('Enter the password that protects this backup.');
      return;
    }
    if (_repoType != 'local' && remoteName.isEmpty) {
      _fail('Give this storage connection a name.');
      return;
    }

    final backendValidationError = _validateBackendFields();
    if (backendValidationError != null) {
      _fail(backendValidationError);
      return;
    }

    // New backups get a random key that never has to be typed by the user.
    // Existing backups keep their current key; both are stored in the vault.
    final repositoryKey = widget.isCreate
        ? generateRepositoryBackupKey(widget.ref.read(vaultServiceProvider))
        : password;

    setState(() => _isLoading = true);

    try {
      final repository = widget.ref.read(ffiRepositoryProvider);
      final repositorySessionFacade = widget.ref.read(
        selectedRepositorySessionFacadeProvider,
      );
      final effectiveRemote = _repoType == 'local' ? 'local' : remoteName;
      final inlineConfig = _buildInlineRcloneConfig();

      if (inlineConfig != null) {
        await repository.registerRemote(effectiveRemote, inlineConfig);
      }

      if (widget.isCreate) {
        await repository.initRepository(effectiveRemote, path, repositoryKey);
      } else {
        final temporaryRepository = RepositoryConfig(
          id: 'setup-preview',
          name: _repositoryName(effectiveRemote, path),
          path: path,
          password: repositoryKey,
          rcloneConfig: inlineConfig == null ? null : jsonEncode(inlineConfig),
          type: _repoType,
          remoteName: effectiveRemote,
        );
        final session = await repositorySessionFacade.connectRepository(
          temporaryRepository,
          serializedRemoteConfig: inlineConfig == null
              ? null
              : jsonEncode(inlineConfig),
        );
        await session.ffiRepository.check(repositoryKey);
      }

      final repo = RepositoryConfig(
        id: const Uuid().v4(),
        name: _repositoryName(effectiveRemote, path),
        path: path,
        password: repositoryKey,
        rcloneConfig: inlineConfig == null ? null : jsonEncode(inlineConfig),
        type: _repoType,
        remoteName: effectiveRemote,
      );

      await widget.ref
          .read(repositoryConfigServiceProvider)
          .addRepository(repo);

      final syncPreferences = await widget.ref
          .read(syncPreferencesServiceProvider)
          .getSettings();
      if (syncPreferences.syncOnConfigurationChange) {
        try {
          await widget.ref
              .read(mirroredRepositorySyncServiceProvider)
              .pushLocalRepositories(onlyRepository: repo);
        } catch (_) {
          // Ignore backend sync failures during local setup.
        }
      }

      final onCompleted = widget.onCompleted;
      if (onCompleted != null) {
        await onCompleted();
      } else if (mounted) {
        returnToThreeTabShell(Navigator.of(context));
      }
    } catch (e) {
      debugPrint('[SetupScreen] manual setup failed: $e');
      if (!mounted) return;
      setState(() => _isLoading = false);
      final isPasswordError = e is FfiException && e.isWrongPassword;
      final vaultError = asVaultException(e);
      final isVaultLocked =
          vaultError?.code == 'vault_locked' ||
          vaultError?.code == 'vault_uninitialized';
      _fail(
        isVaultLocked
            ? 'Unlock Syncter with your password before saving this backup location.'
            : isPasswordError
            ? 'Wrong password — please check and try again'
            : widget.isCreate
            ? 'Could not create the backup location. Check the details and try again.'
            : 'Could not connect to that backup location. Check the details and try again.',
      );
    }
  }
}

// ── OAuth progress overlay ────────────────────────────────────────────────────

class _OAuthOverlay extends ConsumerWidget {
  final OAuthProgressState status;
  final Object? error;

  const _OAuthOverlay({required this.status, this.error});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;

    return Container(
      color: cs.surface.withValues(alpha: 0.95),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 64).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: AccessibleStatus(
                    message: '${status.title}. ${status.detail}',
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (status.step == OAuthStep.selectBucket)
                          const _BucketPicker()
                        else if (status.step == OAuthStep.selectFolder)
                          const _FolderPicker()
                        else if (status.step == OAuthStep.done)
                          _doneContent(context, cs, appTheme)
                        else if (status.step == OAuthStep.error ||
                            error != null)
                          _errorContent(context, ref, cs, appTheme)
                        else
                          _progressContent(ref, cs),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _progressContent(WidgetRef ref, ColorScheme cs) {
    final progress = status.totalStages == 0
        ? null
        : status.currentStage / status.totalStages;
    return Column(
      children: [
        CircularProgressIndicator(color: cs.primary),
        const SizedBox(height: 24),
        Text(
          status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            backgroundColor: cs.surfaceContainerHighest,
            color: cs.primary,
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            status.totalStages == 0
                ? 'Preparing'
                : 'Step ${status.currentStage} of ${status.totalStages}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _StageTimeline(status: status),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _doneContent(
    BuildContext context,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        QuietIcon('circle-check', color: appTheme.success, size: 64),
        const SizedBox(height: 16),
        Text(
          'Connected!',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _errorContent(
    BuildContext context,
    WidgetRef ref,
    ColorScheme cs,
    AppThemeTokens appTheme,
  ) {
    return Column(
      children: [
        QuietIcon('circle-alert', color: cs.error, size: 64),
        const SizedBox(height: 16),
        Text(
          status.title.isEmpty ? 'Something went wrong' : status.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: cs.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          error?.toString() ?? 'An error occurred',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.8)),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          icon: const QuietIcon('refresh-cw'),
          label: const Text('Try Again'),
        ),
      ],
    );
  }
}

class _StageTimeline extends StatelessWidget {
  final OAuthProgressState status;

  const _StageTimeline({required this.status});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final stages = _stagesForProvider(status.provider);

    return Column(
      children: [
        for (var index = 0; index < stages.length; index++)
          Padding(
            padding: EdgeInsets.only(
              bottom: index == stages.length - 1 ? 0 : 10,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                index + 1 < status.currentStage
                    ? QuietIcon('circle-check', size: 18, color: cs.primary)
                    : Icon(
                        index + 1 == status.currentStage
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 18,
                        color: index + 1 <= status.currentStage
                            ? cs.primary
                            : cs.onSurface.withValues(alpha: 0.25),
                      ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    stages[index],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: index + 1 == status.currentStage
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: index + 1 <= status.currentStage
                          ? cs.onSurface
                          : cs.onSurface.withValues(alpha: appTheme.mutedLow),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  List<String> _stagesForProvider(String provider) {
    if (provider == 'cloudflare') {
      return const [
        'Read cloud account',
        'Choose or confirm the destination bucket',
        'Create cloud credentials',
        'Build the remote configuration',
        'Connect the cloud backend',
        'Create the encrypted backup',
        'Save the backup location',
      ];
    }

    return const [
      'Open the provider authorization page',
      'Wait for browser sign-in to finish',
      'Exchange the authorization for credentials',
      'Load provider-specific cloud details',
      'Build the remote configuration',
      'Connect to cloud & verify access',
      'Choose a folder on the cloud storage',
      'Create the encrypted backup',
      'Save the backup location',
    ];
  }
}

// ── Cloudflare bucket picker ──────────────────────────────────────────────────

class _BucketPicker extends ConsumerWidget {
  const _BucketPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final buckets = controller.pendingBuckets;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Column(
      children: [
        const QuietIcon('database', size: 48),
        const SizedBox(height: 16),
        Text(
          'Select R2 Bucket',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Choose the bucket to use as the backup destination.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurface.withValues(alpha: 0.6)),
        ),
        const SizedBox(height: 20),
        ...buckets.map(
          (b) => Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: const QuietIcon('folder'),
              title: Text(b.bucketName),
              subtitle: Text(b.accountId, style: const TextStyle(fontSize: 11)),
              onTap: () => controller.selectBucket(b.bucketName),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

// ── Cloud folder picker (Google Drive / OneDrive) ─────────────────────────────

class _FolderPicker extends ConsumerStatefulWidget {
  const _FolderPicker();

  @override
  ConsumerState<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends ConsumerState<_FolderPicker> {
  final _newFolderCtrl = TextEditingController();

  @override
  void dispose() {
    _newFolderCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final status =
        ref.watch(oAuthControllerProvider).value ??
        const OAuthProgressState.idle();
    final folders = controller.pendingFolders;
    final repoName = controller.pendingRepoName;
    final cs = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    final isBusy = status.isBusy;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const QuietIcon('folder-open', size: 48),
        const SizedBox(height: 16),
        const Text(
          'Choose a folder',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Text(
          'Select where to store your backup. A new encrypted folder named '
          '"$repoName" will be created inside the chosen location.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: cs.onSurface.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 8),
        // Hint banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QuietIcon('folder-plus', size: 15, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'The backup folder "$repoName" will be created inside the location you select.',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.onSurface.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (status.actionError != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: appTheme.dangerSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: appTheme.danger.withValues(alpha: 0.3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                QuietIcon('circle-alert', size: 16, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    status.actionError!,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: appTheme.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _newFolderCtrl,
          enabled: !isBusy,
          decoration: InputDecoration(
            labelText: 'Create a new parent folder',
            hintText: 'e.g. Backups',
            helperText: 'A new folder will be created on the cloud, then your encrypted backup will be placed inside it.',
            prefixIcon: const QuietIcon('folder-plus'),
            suffixIcon: TextButton(
              onPressed: isBusy
                  ? null
                  : () => controller.createFolder(_newFolderCtrl.text),
              child: const Text('Create & use'),
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onSubmitted: isBusy
              ? null
              : (_) => controller.createFolder(_newFolderCtrl.text),
        ),
        const SizedBox(height: 16),
        if (isBusy) ...[
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        AbsorbPointer(
          absorbing: isBusy,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: const QuietIcon('cloud'),
                  title: const Text('Root (top level)'),
                  subtitle: const Text(
                    'Create the backup folder at the top level of your storage',
                  ),
                  onTap: () => controller.selectFolder(null),
                ),
              ),
              if (folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No top-level folders found. You can use the root location or create a new folder above.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    'Or choose an existing folder:',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(
                    child: Column(
                      children: folders
                          .map(
                            (f) => Card(
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              child: ListTile(
                                leading: const QuietIcon('folder'),
                                title: Text(f.name),
                                onTap: () => controller.selectFolder(f.path),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: () => ref.read(oAuthControllerProvider.notifier).cancel(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
