import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/folder_access.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../../settings/presentation/tone_form_widgets.dart';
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

    await showToneSheet<void>(
      context,
      title: isCreate ? 'Create backup location' : 'Connect backup location',
      showClose: true,
      builder: (sheetContext) {
        return _ManualForm(
          isCreate: isCreate,
          presetBackend: presetBackend,
          ref: ref,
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
      body: modalActive
          ? _OAuthOverlay(status: status, error: oauthState.error)
          : _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final support = RepositoryCapabilities.localRepositoryCreationSupport;
    final canCreateLocal = support.isAvailable;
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
        ),
        const SizedBox(height: 24),
        ToneGroup(
          children: [
            Opacity(
              opacity: canCreateLocal ? 1 : 0.45,
              child: ToneListRow(
                title: 'This device',
                leading: const ToneTile(icon: 'laptop', role: ToneRole.device),
                onTap: canCreateLocal
                    ? () => _showManualSetupSheet(
                        isCreate: true,
                        presetBackend: 'local',
                      )
                    : null,
              ),
            ),
            ToneListRow(
              title: 'Cloud or remote storage',
              leading: const ToneTile(icon: 'cloud', role: ToneRole.cloud),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
              ),
            ),
            ToneListRow(
              title: 'Connect an existing backup',
              leading: const ToneTile(icon: 'link', role: ToneRole.cloud),
              onTap: () => _showManualSetupSheet(isCreate: false),
            ),
          ],
        ),
        if (!wide && !canCreateLocal) ...[
          const SizedBox(height: 24),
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
        : SizedBox(
            height: 684,
            child: Center(
              child: ToneEmptyState(
                subject: ToneIllustrationSubject.offline,
                title: 'This device is not available',
                body: unavailableBody,
              ),
            ),
          );

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 560, child: left),
          const SizedBox(width: 80),
          Expanded(child: right),
        ],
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
        const ToneSelectOption(value: 'local', label: 'This device'),
      const ToneSelectOption(
        value: 's3',
        label: 'S3 / compatible object storage',
      ),
      const ToneSelectOption(value: 'b2', label: 'Backblaze B2'),
      const ToneSelectOption(value: 'sftp', label: 'SFTP'),
      const ToneSelectOption(value: 'smb', label: 'SMB / CIFS'),
      const ToneSelectOption(value: 'webdav', label: 'WebDAV'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ToneSectionLabel('Storage'),
        const SizedBox(height: 8),
        ToneSelectField<String>(
          value: _repoType,
          options: backendItems,
          onChanged: _isLoading
              ? null
              : (value) {
                  if (value != null) {
                    _setRepoType(value);
                  }
                },
        ),
        if (_repoType != 'local') ...[
          const SizedBox(height: 16),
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
          const ToneSectionLabel('Connection'),
          const SizedBox(height: 8),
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
            const SizedBox(height: 12),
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
            const SizedBox(height: 12),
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
            const SizedBox(height: 12),
            ToneSelectField<String>(
              label: 'WebDAV vendor',
              value: _webdavVendor,
              options: const [
                ToneSelectOption(value: 'other', label: 'Other / generic'),
                ToneSelectOption(value: 'nextcloud', label: 'Nextcloud'),
                ToneSelectOption(value: 'owncloud', label: 'ownCloud'),
                ToneSelectOption(value: 'fastmail', label: 'Fastmail Files'),
                ToneSelectOption(
                  value: 'sharepoint',
                  label: 'SharePoint Online',
                ),
                ToneSelectOption(
                  value: 'sharepoint-ntlm',
                  label: 'SharePoint NTLM',
                ),
                ToneSelectOption(
                  value: 'rclone',
                  label: 'rclone WebDAV server',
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
            const SizedBox(height: 12),
            _field(
              ctrl: _userCtrl,
              label: 'WebDAV username',
              hint: _webdavVendor == 'sharepoint-ntlm'
                  ? 'DOMAIN\\username'
                  : 'username',
            ),
            const SizedBox(height: 12),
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
        const SizedBox(height: 20),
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
            style: context.toneBody.copyWith(fontSize: 12.5),
          ),
        ],
        const SizedBox(height: 24),
        const ToneSectionLabel('Security'),
        const SizedBox(height: 8),
        if (widget.isCreate)
          Text(
            'Syncter creates a random encryption key for this backup and '
            'keeps it safe with your Syncter password.',
            style: context.toneBody,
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
        const SizedBox(height: 20),
        ToneButton(
          label: widget.isCreate ? 'Create' : 'Connect',
          onPressed: _submit,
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
    TextInputType? keyboardType,
  }) {
    final mono = context.mono;
    return ToneField(
      controller: ctrl,
      label: label,
      hint: hint,
      note: helper,
      obscureText: obscure,
      keyboardType: keyboardType,
      enabled: !_isLoading,
      trailing: onPickFolder != null
          ? IconButton(
              tooltip: 'Choose folder',
              onPressed: _isLoading ? null : onPickFolder,
              icon: QuietGlyph('folder', size: 16, color: mono.muted),
            )
          : onToggleObscure != null
          ? IconButton(
              tooltip: obscure ? 'Show password' : 'Hide password',
              onPressed: _isLoading ? null : onToggleObscure,
              icon: QuietGlyph('eye', size: 16, color: mono.muted),
            )
          : null,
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
    final mono = context.mono;
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    if (wide &&
        (status.step == OAuthStep.selectBucket ||
            status.step == OAuthStep.selectFolder)) {
      return status.step == OAuthStep.selectBucket
          ? const _BucketPicker()
          : const _FolderPicker();
    }
    Widget content;
    if (status.step == OAuthStep.selectBucket) {
      content = const _BucketPicker();
    } else if (status.step == OAuthStep.selectFolder) {
      content = const _FolderPicker();
    } else if (status.step == OAuthStep.done) {
      final title = status.title == 'Connected' || status.title.isEmpty
          ? 'Connected!'
          : status.title;
      content = ToneEmptyState(
        subject: ToneIllustrationSubject.done,
        title: title,
        body: status.detail.isEmpty
            ? 'The connection succeeded and the backup is available to use.'
            : status.detail,
      );
    } else if (status.step == OAuthStep.error || error != null) {
      content = ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: status.title.isEmpty ? 'Something went wrong' : status.title,
        body: error?.toString() ?? 'An error occurred',
        actionLabel: 'Try Again',
        actionIcon: 'refresh-cw',
        onAction: () => ref.read(oAuthControllerProvider.notifier).cancel(),
      );
    } else {
      content = AccessibleStatus(
        message: '${status.title}. ${status.detail}',
        child: _progressContent(context, ref),
      );
    }

    return ColoredBox(
      color: mono.canvas,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - 64).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: content,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _progressContent(BuildContext context, WidgetRef ref) {
    final stages = _stagesForProvider(status.provider);
    final total = status.totalStages == 0 ? stages.length : status.totalStages;
    final current = status.currentStage < 1
        ? 1
        : status.currentStage.clamp(1, total);
    final active = (current - 1).clamp(0, total - 1);
    final fraction = total == 0 ? 0.0 : current / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ToneSteps(count: total, active: active, role: ToneRole.cloud),
        const SizedBox(height: 24),
        const Center(
          child: ToneIllustration(ToneIllustrationSubject.connect, size: 200),
        ),
        const SizedBox(height: 20),
        Text(
          status.title,
          textAlign: TextAlign.center,
          style: context.toneSheetTitle,
        ),
        const SizedBox(height: 8),
        Text(
          status.detail,
          textAlign: TextAlign.center,
          style: context.toneBody,
        ),
        const SizedBox(height: 20),
        ToneProgressBar(value: fraction.clamp(0.0, 1.0), role: ToneRole.cloud),
        const SizedBox(height: 8),
        Text(
          'Step $current of $total',
          style: context.toneCaption.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 18),
        ToneStageTimeline(
          stages: stages,
          current: current,
          role: ToneRole.cloud,
        ),
        const SizedBox(height: 24),
        Center(
          child: ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            onPressed: () =>
                ref.read(oAuthControllerProvider.notifier).cancel(),
          ),
        ),
      ],
    );
  }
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

// ── Cloudflare bucket picker ──────────────────────────────────────────────────

class _BucketPicker extends ConsumerWidget {
  const _BucketPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(oAuthControllerProvider.notifier);
    final buckets = controller.pendingBuckets;
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    void cancel() => ref.read(oAuthControllerProvider.notifier).cancel();

    final rows = ToneGroup(
      children: [
        for (final bucket in buckets)
          ToneListRow(
            title: bucket.bucketName,
            subtitle: 'account ${bucket.accountId}',
            leading: const ToneTile(icon: 'folder', role: ToneRole.cloud),
            trailingChevron: false,
            onTap: () => controller.selectBucket(bucket.bucketName),
          ),
      ],
    );

    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 48,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 680,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TonePushedHeader(
                    title: 'Select R2 Bucket',
                    subtitle:
                        'Choose the bucket to use as the backup destination.',
                    onBack: cancel,
                  ),
                  const SizedBox(height: 24),
                  const ToneSteps(count: 7, active: 3, role: ToneRole.cloud),
                  const SizedBox(height: 24),
                  rows,
                  const SizedBox(height: 24),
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
                  ),
                ],
              ),
            ),
            const SizedBox(width: 60),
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
                    ToneIllustrationSubject.connect,
                    size: 380,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const ToneSteps(count: 7, active: 3, role: ToneRole.cloud),
        const SizedBox(height: 24),
        const Center(
          child: ToneIllustration(ToneIllustrationSubject.connect, size: 180),
        ),
        const SizedBox(height: 20),
        Text(
          'Select R2 Bucket',
          textAlign: TextAlign.center,
          style: context.toneSheetTitle,
        ),
        const SizedBox(height: 8),
        Text(
          'Choose the bucket to use as the backup destination.',
          textAlign: TextAlign.center,
          style: context.toneBody,
        ),
        const SizedBox(height: 32),
        rows,
        const SizedBox(height: 24),
        Center(
          child: ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            onPressed: cancel,
          ),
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
    final mono = context.mono;
    final brightness = Theme.of(context).brightness;
    final accent = ToneRole.cloud.accent(brightness);
    final isBusy = status.isBusy;
    final total = status.totalStages > 0 ? status.totalStages : 9;
    final active = status.currentStage > 0
        ? (status.currentStage - 1).clamp(0, total - 1)
        : 6;
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    void cancel() => ref.read(oAuthControllerProvider.notifier).cancel();
    final folderBody =
        'Select where to store your backup. A new encrypted folder named '
        '"$repoName" will be created inside the chosen location.';

    final hint = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          accent.withValues(alpha: brightness == Brightness.dark ? 0.12 : 0.08),
          mono.surface,
        ),
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToneIcon(
            'folder-plus',
            size: 20,
            role: ToneRole.cloud,
            color: accent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'The backup folder "$repoName" will be created inside the location you select.',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 11.5,
                height: 15 / 11.5,
                color: mono.ink.withValues(alpha: 0.78),
              ),
            ),
          ),
        ],
      ),
    );

    final newFolderField = ToneField(
      controller: _newFolderCtrl,
      label: 'Create a new parent folder',
      hint: 'e.g. Backups',
      note: 'A new folder will be created on the cloud, then your encrypted backup will be placed inside it.',
      enabled: !isBusy,
      onFieldSubmitted: (value) {
        if (!isBusy) controller.createFolder(value);
      },
      trailing: ToneButton(
        label: 'Create & use',
        kind: ToneButtonKind.secondary,
        compact: true,
        onPressed: isBusy
            ? null
            : () => controller.createFolder(_newFolderCtrl.text),
      ),
    );

    final busyRow = isBusy
        ? Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    status.detail,
                    style: context.toneCaption.copyWith(fontSize: 12),
                  ),
                ),
              ],
            ),
          )
        : const SizedBox.shrink();

    final rootGroup = ToneGroup(
      children: [
        ToneListRow(
          title: 'Root (top level)',
          subtitle: 'Create the backup folder at the top level of your storage',
          leading: const ToneTile(icon: 'cloud', role: ToneRole.cloud),
          trailingChevron: false,
          onTap: isBusy ? null : () => controller.selectFolder(null),
        ),
      ],
    );

    final foldersSection = folders.isEmpty
        ? Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'No top-level folders found. You can use the root location or create a new folder above.',
              textAlign: TextAlign.center,
              style: context.toneCaption.copyWith(
                fontSize: 12,
                color: mono.faint,
              ),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              Text(
                'Or choose an existing folder:',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: mono.muted,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: ToneGroup(
                    children: [
                      for (final folder in folders)
                        ToneListRow(
                          title: folder.name,
                          subtitle: '$repoName inside ${folder.name}',
                          leading: const ToneRowGlyph('folder'),
                          trailingChevron: false,
                          onTap: isBusy
                              ? null
                              : () => controller.selectFolder(folder.path),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );

    final errorBanner = status.actionError != null
        ? Padding(
            padding: const EdgeInsets.only(top: 12),
            child: ToneBanner(
              role: ToneRole.rose,
              icon: 'circle-alert',
              title: status.actionError!,
            ),
          )
        : const SizedBox.shrink();

    if (wide) {
      return QuietPage(
        maxWidth: 1200,
        vertical: 48,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 680,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TonePushedHeader(
                    title: 'Choose a folder',
                    subtitle: folderBody,
                    onBack: cancel,
                  ),
                  const SizedBox(height: 24),
                  hint,
                  errorBanner,
                  const SizedBox(height: 16),
                  newFolderField,
                  busyRow,
                  const SizedBox(height: 16),
                  rootGroup,
                  foldersSection,
                  const SizedBox(height: 24),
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
                  ),
                ],
              ),
            ),
            const SizedBox(width: 60),
            Expanded(
              child: Container(
                height: 684,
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
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ToneSteps(count: total, active: active, role: ToneRole.cloud),
        const SizedBox(height: 24),
        Text(
          'Choose a folder',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 18,
            height: 24 / 18,
            fontWeight: FontWeight.w700,
            color: mono.ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          folderBody,
          textAlign: TextAlign.center,
          style: context.toneCaption.copyWith(fontSize: 13, height: 19 / 13),
        ),
        const SizedBox(height: 16),
        hint,
        errorBanner,
        const SizedBox(height: 16),
        newFolderField,
        busyRow,
        const SizedBox(height: 16),
        rootGroup,
        foldersSection,
        const SizedBox(height: 20),
        Center(
          child: ToneButton(
            label: 'Cancel',
            kind: ToneButtonKind.quiet,
            onPressed: cancel,
          ),
        ),
      ],
    );
  }
}
