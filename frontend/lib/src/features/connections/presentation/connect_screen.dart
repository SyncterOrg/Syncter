import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/storage_login.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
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
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_steps.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/account_status_provider.dart';
import '../../account/application/workspace_providers.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/storage_kind.dart';
import '../../permissions/presentation/permission_widgets.dart';
import '../../settings/presentation/tone_form_widgets.dart';
import '../../setup/presentation/repository_create_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../application/connect_controller.dart';
import '../data/connection_service.dart';
import '../domain/connection.dart';
import '../domain/static_connection_config.dart';
import 'own_storage_app_section.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  /// The backup whose storage signs in again. The screen then closes with the
  /// saved row. Null connects a new storage.
  final RepositoryConfig? reconnectRepository;

  /// Where the browser came back to when a sign-in on the web left the page.
  final Uri? webReturn;

  /// Goes on to a backup already stored there instead of creating one.
  final bool connectExisting;

  const ConnectScreen({
    super.key,
    this.reconnectRepository,
    this.webReturn,
    this.connectExisting = false,
  });

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  bool _handledCompletion = false;
  _ProviderAttempt? _lastAttempt;
  String? _selectedProvider;
  _ProviderAttempt? _paneAttempt;
  UiErrorCopy? _paneNetworkNotice;

  /// Shows the form of a browser sign-in, to correct the person's own app.
  bool _correctOwnApp = false;

  /// The storage type of the backup to reconnect, null when its row does not
  /// say: the person then picks it from the list.
  late final String? _reconnectProvider = _providerOf(
    widget.reconnectRepository,
  );

  @override
  void initState() {
    super.initState();
    final webReturn = widget.webReturn;
    if (webReturn == null && !_isOAuthProvider(_reconnectProvider)) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (webReturn == null) {
        unawaited(_startOAuthReconnect());
        return;
      }
      unawaited(
        ref
            .read(connectControllerProvider.notifier)
            .resumeFromWebCallback(
              webReturn,
              reconnect: widget.reconnectRepository,
            ),
      );
    });
  }

  Future<void> _startOAuthReconnect() async {
    final open = await ref
        .read(connectControllerProvider.notifier)
        .startOAuth(
          provider: _reconnectProvider!,
          sameApp: true,
          reconnect: widget.reconnectRepository,
        );
    // This page has nothing to show without the sign-in.
    if (!open && mounted) await Navigator.of(context).maybePop();
  }

  /// Signs a backup in once more. When the person's own app was refused, the
  /// form opens, so its keys can be corrected.
  Future<void> _retryOAuthReconnect() async {
    var own = false;
    try {
      final app = await ref
          .read(connectControllerProvider.notifier)
          .ownApp(_reconnectProvider!, reconnect: widget.reconnectRepository);
      own = app.used;
    } on Object catch (error) {
      debugPrint('[ConnectScreen] own app not read: $error');
    }
    if (!mounted) return;
    if (own) {
      setState(() => _correctOwnApp = true);
    } else {
      await _startOAuthReconnect();
    }
  }

  void _showProviderSheet(
    String provider, {
    _ProviderAttempt? initialAttempt,
    UiErrorCopy? networkNotice,
  }) {
    if (MediaQuery.sizeOf(context).width >= 1200) {
      // Desktop: the provider form replaces the illustration card in the
      // right-hand pane instead of opening a side panel.
      setState(() {
        _selectedProvider = provider;
        _paneAttempt = initialAttempt;
        _paneNetworkNotice = networkNotice;
      });
      return;
    }

    showToneSheet<void>(
      context,
      title: _sheetTitleFor(provider, networkNotice: networkNotice),
      showClose: true,
      builder: (ctx) => _ProviderSheet(
        provider: provider,
        reconnect: widget.reconnectRepository,
        ref: ref,
        initialAttempt: initialAttempt,
        networkNotice: networkNotice,
        onAttempt: (attempt) => _lastAttempt = attempt,
        onStartFailed: _showStartFailure,
      ),
    );
  }

  void _showStartFailure(Object error) {
    if (!mounted) return;
    debugPrint('[ConnectScreen] start failed: $error');
    final notice = uiErrorCopy(error);
    final attempt = _lastAttempt;
    if (notice.code == 'LOCAL_NETWORK_DENIED' && attempt != null) {
      ref.read(connectControllerProvider.notifier).cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showProviderSheet(
          attempt.provider,
          initialAttempt: attempt,
          networkNotice: localNetworkDeniedCopy(),
        );
      });
      return;
    }
    showToneToast(
      context,
      message: uiErrorMessage(
        error,
        fallback:
            'Could not start the connection. Check the details and try again.',
      ),
      type: ToneToastType.error,
      actionLabel: 'Retry',
      onAction: _retryConnect,
    );
  }

  void _retryConnect() {
    final attempt = _lastAttempt;
    ref.read(connectControllerProvider.notifier).cancel();

    if (_isOAuthProvider(_reconnectProvider)) {
      unawaited(_retryOAuthReconnect());
      return;
    }
    // Reconnecting with a typed login: the form is back, with what was typed.
    if (attempt == null || _reconnectProvider != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showProviderSheet(attempt.provider, initialAttempt: attempt);
    });
  }

  /// Closes this page with the backup as it is stored now.
  Future<void> _backTo(
    NavigatorState navigator,
    RepositoryConfig backup,
  ) async {
    RepositoryConfig? saved;
    try {
      saved = await ref
          .read(repositoryConfigServiceProvider)
          .getRepository(backup.id);
    } on Object catch (error) {
      debugPrint('[ConnectScreen] backup not read: $error');
    }
    if (mounted) navigator.pop(saved ?? backup);
  }

  /// Opens the next page of the setup for the new storage.
  Future<void> _goOnWith(NavigatorState navigator, String connectionId) async {
    Connection? connection;
    try {
      connection = await ref
          .read(connectionServiceProvider)
          .getConnection(connectionId);
    } on Object catch (error) {
      debugPrint('[ConnectScreen] connection not read: $error');
    }
    if (!mounted) return;
    if (connection == null) {
      showToneToast(
        context,
        message: 'The storage is connected, but the next page did not open',
        sub: 'Go back and choose it from the list.',
        type: ToneToastType.warning,
      );
      return;
    }
    final next = connection;
    await navigator.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => RepositoryCreateScreen(
          connection: next,
          connectExisting: widget.connectExisting,
        ),
      ),
    );
  }

  void _closeError() {
    ref.read(connectControllerProvider.notifier).cancel();
    if (_isOAuthProvider(_reconnectProvider)) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    if (mounted) {
      setState(() {
        _selectedProvider = null;
        _paneAttempt = null;
        _paneNetworkNotice = null;
      });
    }
  }

  void _openLocalSetup() {
    ref.read(connectControllerProvider.notifier).cancel();
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SetupScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    ref.listen<AsyncValue<ConnectProgressState>>(connectControllerProvider, (
      previous,
      next,
    ) {
      final step = next.value?.step ?? ConnectStep.idle;

      if (step != ConnectStep.done) {
        _handledCompletion = false;
        return;
      }
      if (_handledCompletion) return;
      _handledCompletion = true;
      _lastAttempt = null;

      final reconnected = widget.reconnectRepository;
      final detail = next.value?.detail ?? '';
      if (reconnected == null) {
        showToneToast(
          context,
          message: 'Connected!',
          sub: detail.isEmpty ? null : detail,
          type: ToneToastType.success,
        );
      }

      final connectionId = next.value?.resultConnectionId;
      // Stay on the navigator this screen was pushed into: setup runs either
      // full-screen or inside the Backup or Files tab.
      final navigator = Navigator.of(context);

      Future.delayed(
        reduceMotion ? Duration.zero : const Duration(milliseconds: 700),
        () {
          if (!mounted) return;
          ref.read(connectControllerProvider.notifier).cancel();

          if (reconnected != null) {
            unawaited(_backTo(navigator, reconnected));
          } else if (connectionId != null) {
            unawaited(_goOnWith(navigator, connectionId));
          }
        },
      );
    });

    final connectState = ref.watch(connectControllerProvider);
    final status = connectState.value ?? const ConnectProgressState.idle();
    final step = status.step;
    final modalActive = step != ConnectStep.idle || connectState.hasError;

    return Scaffold(
      backgroundColor: context.mono.canvas,
      body: modalActive
          ? _ConnectOverlay(
              status: status,
              error: connectState.error,
              provider:
                  _lastAttempt?.provider ??
                  _reconnectProvider ??
                  status.provider,
              onRetry: _lastAttempt != null || _reconnectProvider != null
                  ? _retryConnect
                  : null,
              onUseThisDevice:
                  widget.reconnectRepository == null &&
                      RepositoryCapabilities.canCreateLocalRepository
                  ? _openLocalSetup
                  : null,
              onClose: _closeError,
            )
          : _reconnectProvider != null
          ? _buildReconnectBody(context, _reconnectProvider)
          : _buildBody(context),
    );
  }

  /// A typed login (S3, SFTP, SMB, …) signs in again with the same form that
  /// connected it. Only its secrets have to be typed.
  Widget _buildReconnectBody(BuildContext context, String provider) {
    // The browser is about to open.
    if (_isOAuthProvider(provider) && !_correctOwnApp) {
      return const SizedBox.expand();
    }
    final backup = widget.reconnectRepository!;
    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TonePushedHeader(
            title: 'Reconnect ${_connectProviderLabel(provider)}',
            subtitle: 'Sign in again to use “${backup.name}”.',
            onBack: () => Navigator.maybePop(context),
            wideTitleSize: 32,
          ),
          const SizedBox(height: 24),
          _ProviderSheet(
            provider: provider,
            reconnect: backup,
            ref: ref,
            initialAttempt: _lastAttempt ?? _attemptFrom(provider, backup),
            embedded: true,
            onAttempt: (attempt) => _lastAttempt = attempt,
            onStartFailed: _showStartFailure,
          ),
        ],
      ),
    );
  }

  /// In a workspace, the storage already in use there comes first. Personal
  /// connections are never offered in a workspace, and workspace connections
  /// are never offered in Personal.
  List<Widget> _workspaceStorageGroups(BuildContext context) {
    if (ref.watch(activeSpaceProvider).isEmpty) return const [];
    final connections =
        ref.watch(workspaceStorageConnectionsProvider).asData?.value ??
        const [];
    if (connections.isEmpty) return const [];
    return [
      ToneGroup(
        label: 'In this workspace',
        children: [
          for (final connection in connections)
            ToneListRow(
              key: AppTestKeys.workspaceStorage(connection.id),
              title: connection.displayName,
              leading: const ToneTile(icon: 'cloud', role: ToneRole.cloud),
              minHeight: 48,
              verticalPadding: 4,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RepositoryCreateScreen(
                    connection: connection,
                    connectExisting: widget.connectExisting,
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }

  Widget _buildBody(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1200;
    final groups = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TonePushedHeader(
          title: 'Use cloud storage',
          subtitle: 'Connect a provider you already use.',
          onBack: () => Navigator.maybePop(context),
          wideTitleSize: 32,
        ),
        SizedBox(height: wide ? 60 : 21),
        ..._workspaceStorageGroups(context),
        ToneGroup(
          label: 'Cloud',
          children: [
            _providerRow(
              provider: 'google',
              title: 'Google Drive',
              leading: const ToneTile(provider: 'google-drive'),
            ),
            _providerRow(
              provider: 'onedrive',
              title: 'OneDrive',
              leading: const ToneTile(provider: 'onedrive'),
            ),
            _providerRow(
              provider: 'dropbox',
              title: 'Dropbox',
              leading: const ToneTile(provider: 'dropbox'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ToneGroup(
          label: 'Object storage',
          children: [
            _providerRow(
              provider: 'cloudflare',
              title: 'Cloudflare R2',
              leading: const ToneTile(provider: 'cloudflare'),
            ),
            _providerRow(
              provider: 'b2',
              title: 'Backblaze B2',
              leading: const ToneTile(provider: 'backblaze'),
            ),
            _providerRow(
              provider: 's3',
              title: 'S3 compatible',
              leading: const ToneTile(provider: 'amazon-s3'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ToneGroup(
          label: 'Self-hosted',
          children: [
            _providerRow(
              provider: 'sftp',
              title: 'SFTP',
              leading: const ToneTile(icon: 'server', role: ToneRole.device),
            ),
            _providerRow(
              provider: 'smb',
              title: 'SMB',
              leading: const ToneTile(icon: 'server', role: ToneRole.device),
            ),
            _providerRow(
              provider: 'webdav',
              title: 'WebDAV',
              leading: const ToneTile(icon: 'network', role: ToneRole.device),
            ),
          ],
        ),
      ],
    );
    if (!wide) return QuietPage(maxWidth: 560, child: groups);
    final selectedProvider = _selectedProvider;
    final Widget right;
    if (selectedProvider == null) {
      right = Container(
        height: 684,
        decoration: BoxDecoration(
          color: context.mono.surface,
          border: Border.all(color: context.mono.line),
          borderRadius: BorderRadius.circular(ToneRadius.card),
        ),
        alignment: Alignment.center,
        child: const ToneIllustration(
          ToneIllustrationSubject.connect,
          size: 420,
        ),
      );
    } else {
      final attempt = _paneAttempt;
      right = Container(
        height: 684,
        decoration: BoxDecoration(
          color: context.mono.surface,
          border: Border.all(color: context.mono.line),
          borderRadius: BorderRadius.circular(ToneRadius.card),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 26, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _sheetTitleFor(
                        selectedProvider,
                        networkNotice: _paneNetworkNotice,
                      ),
                      style: context.toneSheetTitle,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => setState(() {
                      _selectedProvider = null;
                      _paneAttempt = null;
                      _paneNetworkNotice = null;
                    }),
                    icon: QuietGlyph('x', size: 18, color: context.mono.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(36, 0, 36, 32),
                child: _ProviderSheet(
                  key: ValueKey(
                    'desktop-pane-$selectedProvider-${attempt?.hashCode ?? 0}',
                  ),
                  provider: selectedProvider,
                  reconnect: widget.reconnectRepository,
                  ref: ref,
                  initialAttempt: attempt,
                  networkNotice: _paneNetworkNotice,
                  embedded: true,
                  onAttempt: (attempt) => _lastAttempt = attempt,
                  onStartFailed: _showStartFailure,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 460, child: groups),
          const SizedBox(width: 60),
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

  Widget _providerRow({
    required String provider,
    required String title,
    required Widget leading,
  }) {
    final row = ToneListRow(
      key: AppTestKeys.provider(provider),
      title: title,
      leading: leading,
      minHeight: 48,
      verticalPadding: 4,
      selected: _selectedProvider == provider,
      onTap: () => _showProviderSheet(provider),
    );
    if (_selectedProvider != provider) return row;
    return ColoredBox(color: context.mono.raised, child: row);
  }
}

// ── Provider attempt values ──────────────────────────────────────────────────

/// The non-secret fields of one connection attempt.
///
/// Secrets are deliberately not stored here: a retry re-opens the sheet with
/// everything the user typed except passwords, keys, and tokens.
class _ProviderAttempt {
  final String provider;
  final bool ownApp;

  /// The person picked the app, instead of getting the saved one.
  final bool appChosen;
  final String account;
  final String host;
  final String port;
  final String username;
  final String domain;
  final String url;
  final String webdavVendor;
  final String s3Provider;
  final String region;
  final String sftpKeyFile;

  const _ProviderAttempt({
    required this.provider,
    this.ownApp = false,
    this.appChosen = false,
    this.account = '',
    this.host = '',
    this.port = '',
    this.username = '',
    this.domain = '',
    this.url = '',
    this.webdavVendor = 'other',
    this.s3Provider = 'AWS',
    this.region = '',
    this.sftpKeyFile = '',
  });
}

bool _isOAuthProvider(String? provider) =>
    provider == 'google' || provider == 'onedrive' || provider == 'dropbox';

/// The form a backup's storage was connected with, from the fields its row
/// still shows.
String? _providerOf(RepositoryConfig? backup) {
  if (backup == null) return null;
  final kind = storageKindOf(backup);
  return kind == 'local' ? null : kind;
}

_ProviderAttempt _attemptFrom(String provider, RepositoryConfig backup) {
  final display = storageLoginDisplayOf(backup.rcloneConfig);
  return _ProviderAttempt(
    provider: provider,
    account: display['account'] ?? '',
    host: display['host'] ?? '',
    port: display['port'] ?? '',
    username: display['user'] ?? '',
    url: display['url'] ?? display['endpoint'] ?? '',
    s3Provider: display['provider'] ?? 'AWS',
    region: display['region'] ?? '',
    webdavVendor: display['vendor'] ?? 'other',
    domain: display['domain'] ?? '',
    sftpKeyFile: display['key_file'] ?? '',
  );
}

String _sheetTitleFor(String provider, {UiErrorCopy? networkNotice}) {
  if (networkNotice != null && provider == 'sftp') {
    return 'Connect SFTP server';
  }
  switch (provider) {
    case 'google':
      return 'Connect Google Drive';
    case 'onedrive':
      return 'Connect Microsoft OneDrive';
    case 'dropbox':
      return 'Connect Dropbox';
    case 'cloudflare':
      return 'Connect Cloudflare R2';
    case 's3':
      return 'Connect S3-compatible storage';
    case 'b2':
      return 'Connect Backblaze B2';
    case 'sftp':
      return 'Connect SFTP';
    case 'smb':
      return 'Connect SMB / CIFS';
    case 'webdav':
      return 'Connect WebDAV';
    default:
      return 'Connect Cloud Storage';
  }
}

// ── Provider sheet ───────────────────────────────────────────────────────────

class _ProviderSheet extends StatefulWidget {
  final String provider;

  /// The backup that signs in again, null for a new storage.
  final RepositoryConfig? reconnect;
  final WidgetRef ref;
  final _ProviderAttempt? initialAttempt;
  final UiErrorCopy? networkNotice;
  final ValueChanged<_ProviderAttempt>? onAttempt;
  final ValueChanged<Object>? onStartFailed;
  final bool embedded;

  const _ProviderSheet({
    super.key,
    required this.provider,
    this.reconnect,
    required this.ref,
    this.initialAttempt,
    this.networkNotice,
    this.onAttempt,
    this.onStartFailed,
    this.embedded = false,
  });

  @override
  State<_ProviderSheet> createState() => _ProviderSheetState();
}

class _ProviderSheetState extends State<_ProviderSheet> {
  final _customClientIdCtrl = TextEditingController();
  final _customClientSecretCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _backendPasswordCtrl = TextEditingController();
  final _domainCtrl = TextEditingController(text: 'WORKGROUP');
  final _urlCtrl = TextEditingController();
  final _regionCtrl = TextEditingController(text: 'us-east-1');
  final _accessKeyCtrl = TextEditingController();
  final _secretKeyCtrl = TextEditingController();
  final _accountCtrl = TextEditingController();
  final _b2KeyCtrl = TextEditingController();
  final _sftpKeyFileCtrl = TextEditingController();
  final _sftpKeyPassphraseCtrl = TextEditingController();

  bool _isLoading = false;
  UiErrorCopy? get _localNetworkNotice => widget.networkNotice;
  bool _ownApp = false;

  /// The person picked an app themselves, so a saved one no longer decides.
  bool _appChosen = false;
  String? _savedClientId;
  String _keptNote = '';

  String _s3Provider = 'AWS';
  String _webdavVendor = 'other';
  final Set<String> _revealed = <String>{};

  @override
  void initState() {
    super.initState();
    final attempt = widget.initialAttempt;
    if (attempt != null) {
      _ownApp = attempt.ownApp;
      _appChosen = attempt.appChosen;
      _accountCtrl.text = attempt.account;
      _hostCtrl.text = attempt.host;
      _portCtrl.text = attempt.port;
      _usernameCtrl.text = attempt.username;
      if (attempt.domain.isNotEmpty) {
        _domainCtrl.text = attempt.domain;
      }
      _urlCtrl.text = attempt.url;
      _webdavVendor = attempt.webdavVendor;
      _s3Provider = _s3Providers.any((o) => o.value == attempt.s3Provider)
          ? attempt.s3Provider
          : 'Other';
      if (attempt.region.isNotEmpty) {
        _regionCtrl.text = attempt.region;
      }
      _sftpKeyFileCtrl.text = attempt.sftpKeyFile;
    }
    _applyDefaultPort();
    if (_offersOwnApp) unawaited(_loadOwnApp());
  }

  /// Reads whether an own app is saved for this provider. A saved one is chosen
  /// from the start: signing in again with another app could hide files that only
  /// the own app opens.
  Future<void> _loadOwnApp() async {
    try {
      final saved = await widget.ref
          .read(connectControllerProvider.notifier)
          .ownApp(widget.provider, reconnect: widget.reconnect);
      final account = await widget.ref.read(engineAccountStatusProvider.future);
      if (!mounted) return;
      setState(() {
        _keptNote = saved.workspaceId.isNotEmpty
            ? 'Syncter keeps the app, encrypted, in this workspace. Its members '
                  'can use it.'
            : account.signedIn
            ? 'Syncter keeps the app, encrypted, for all your devices. The '
                  'Syncter server cannot read it.'
            : 'Syncter keeps the app, encrypted, on this device.';
        if (saved.clientId.isEmpty) return;
        _savedClientId = saved.clientId;
        if (!_appChosen) _ownApp = true;
      });
    } catch (error) {
      debugPrint('[ConnectSheet] own app not read: $error');
    }
  }

  void _applyDefaultPort() {
    if (_portCtrl.text.isNotEmpty) return;
    if (widget.provider == 'sftp') {
      _portCtrl.text = '22';
    } else if (widget.provider == 'smb') {
      _portCtrl.text = '445';
    }
  }

  @override
  void dispose() {
    _customClientIdCtrl.dispose();
    _customClientSecretCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _usernameCtrl.dispose();
    _backendPasswordCtrl.dispose();
    _domainCtrl.dispose();
    _urlCtrl.dispose();
    _regionCtrl.dispose();
    _accessKeyCtrl.dispose();
    _secretKeyCtrl.dispose();
    _accountCtrl.dispose();
    _b2KeyCtrl.dispose();
    _sftpKeyFileCtrl.dispose();
    _sftpKeyPassphraseCtrl.dispose();
    super.dispose();
  }

  bool get _signsInInBrowser => _isOAuthProvider(widget.provider);
  bool get _offersOwnApp =>
      _signsInInBrowser && ownStorageAppWorksHere(widget.provider);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_offersOwnApp) ...[
            OwnStorageAppSection(
              provider: widget.provider,
              ownApp: _ownApp,
              onChanged: (value) => setState(() {
                _appChosen = true;
                _ownApp = value;
              }),
              keptNote: _keptNote,
              savedClientId: _savedClientId,
              clientId: _customClientIdCtrl,
              clientSecret: _customClientSecretCtrl,
              enabled: !_isLoading,
            ),
            const SizedBox(height: 24),
          ],
          if (!_signsInInBrowser) ...[
            const ToneSectionLabel('Storage details'),
            ..._buildStaticFields(),
            if (_localNetworkNotice != null) ...[
              const SizedBox(height: 16),
              ToneBanner(
                role: ToneRole.amber,
                icon: 'wifi-off',
                title: _localNetworkNotice!.title!,
                body: _localNetworkNotice!.message,
                actionLabel: _localNetworkNotice!.actionLabel,
                onAction: () => unawaited(openLocalNetworkSettings()),
              ),
            ],
            const SizedBox(height: 24),
          ],
          ToneButton(
            key: AppTestKeys.connectionSubmit,
            label: _localNetworkNotice != null
                ? 'Try again'
                : _signsInInBrowser
                ? 'Sign in'
                : widget.reconnect != null
                ? 'Reconnect'
                : 'Save connection',
            icon: _localNetworkNotice != null ? 'refresh-cw' : null,
            loading: _isLoading,
            expand: true,
            onPressed: _onConnect,
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    Key? fieldKey,
    String? hint,
    bool obscure = false,
    String? helper,
    TextInputType? keyboardType,
    VoidCallback? onToggleObscure,
  }) {
    return ToneField(
      controller: ctrl,
      fieldKey: fieldKey,
      label: label,
      hint: hint,
      note: helper,
      obscureText: obscure,
      keyboardType: keyboardType,
      enabled: !_isLoading,
      trailing: onToggleObscure == null
          ? null
          : ToneEyeButton(
              obscured: obscure,
              onPressed: _isLoading ? null : onToggleObscure,
            ),
    );
  }

  Widget _secretField(
    TextEditingController ctrl,
    String label, {
    Key? fieldKey,
    String? hint,
    String? helper,
    TextInputType? keyboardType,
  }) {
    final revealed = _revealed.contains(label);
    return _field(
      ctrl,
      label,
      fieldKey: fieldKey,
      hint: hint,
      helper: helper,
      keyboardType: keyboardType,
      obscure: !revealed,
      onToggleObscure: () => setState(() {
        if (!_revealed.remove(label)) _revealed.add(label);
      }),
    );
  }

  List<Widget> _buildStaticFields() {
    final fields = <Widget>[];
    void addField(
      TextEditingController controller,
      String name,
      String label, {
      String? hint,
      bool secret = false,
      String? helper,
      TextInputType? keyboardType,
    }) {
      if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
      final fieldKey = AppTestKeys.connectionField(name);
      fields.add(
        secret
            ? _secretField(
                controller,
                label,
                fieldKey: fieldKey,
                hint: hint,
                helper: helper,
                keyboardType: keyboardType,
              )
            : _field(
                controller,
                label,
                fieldKey: fieldKey,
                hint: hint,
                helper: helper,
                keyboardType: keyboardType,
              ),
      );
    }

    switch (widget.provider) {
      case 's3':
        if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
        fields.add(
          ToneSelectField<String>(
            label: 'S3 provider',
            fieldKey: AppTestKeys.connectionField('s3-provider'),
            value: _s3Provider,
            options: _s3Providers,
            onChanged: _isLoading
                ? null
                : (value) => setState(() => _s3Provider = value ?? 'AWS'),
          ),
        );
        addField(
          _urlCtrl,
          'url',
          'Endpoint URL',
          hint: 'https://s3.example.com',
          keyboardType: TextInputType.url,
        );
        addField(_regionCtrl, 'region', 'Region', hint: 'us-east-1');
        addField(_accessKeyCtrl, 'access-key', 'Access key ID', secret: true);
        addField(
          _secretKeyCtrl,
          'secret-key',
          'Secret access key',
          secret: true,
        );
        break;
      case 'cloudflare':
        addField(
          _urlCtrl,
          'url',
          'Account endpoint',
          hint: 'https://<account ID>.r2.cloudflarestorage.com',
          helper: 'Cloudflare shows it when you create an R2 API token.',
          keyboardType: TextInputType.url,
        );
        addField(_accessKeyCtrl, 'access-key', 'Access key ID', secret: true);
        addField(
          _secretKeyCtrl,
          'secret-key',
          'Secret access key',
          secret: true,
        );
        break;
      case 'b2':
        addField(_accountCtrl, 'account', 'Application key ID', secret: true);
        addField(_b2KeyCtrl, 'key', 'Application key', secret: true);
        break;
      case 'sftp':
        addField(_hostCtrl, 'host', 'SSH host', hint: 'sftp.example.com');
        addField(_portCtrl, 'port', 'Port', keyboardType: TextInputType.number);
        addField(_usernameCtrl, 'username', 'SSH username');
        addField(
          _backendPasswordCtrl,
          'password',
          'Connection password',
          secret: true,
          helper: 'Supply a password, a private key file, or both.',
        );
        addField(
          _sftpKeyFileCtrl,
          'key-file',
          'Private key file (optional)',
          hint: '/home/user/.ssh/id_ed25519',
        );
        addField(
          _sftpKeyPassphraseCtrl,
          'key-passphrase',
          'Private key passphrase (optional)',
          secret: true,
        );
        break;
      case 'smb':
        addField(_hostCtrl, 'host', 'SMB host', hint: 'fileserver.local');
        addField(_portCtrl, 'port', 'Port', keyboardType: TextInputType.number);
        addField(_usernameCtrl, 'username', 'SMB username');
        addField(_domainCtrl, 'domain', 'Domain', hint: 'WORKGROUP');
        addField(
          _backendPasswordCtrl,
          'password',
          'Connection password',
          secret: true,
        );
        break;
      case 'webdav':
        addField(
          _urlCtrl,
          'url',
          'WebDAV URL',
          helper: 'https://example.com/remote.php/dav/files/user/',
          keyboardType: TextInputType.url,
        );
        if (fields.isNotEmpty) fields.add(const SizedBox(height: 16));
        fields.add(
          ToneSelectField<String>(
            label: 'WebDAV vendor',
            fieldKey: AppTestKeys.connectionField('webdav-vendor'),
            value: _webdavVendor,
            options: const [
              ToneSelectOption(value: 'other', label: 'Generic'),
              ToneSelectOption(value: 'nextcloud', label: 'Nextcloud'),
              ToneSelectOption(value: 'owncloud', label: 'ownCloud'),
              ToneSelectOption(value: 'fastmail', label: 'Fastmail Files'),
              ToneSelectOption(value: 'rclone', label: 'rclone server'),
              ToneSelectOption(value: 'sharepoint', label: 'SharePoint'),
              ToneSelectOption(
                value: 'sharepoint-ntlm',
                label: 'SharePoint NTLM',
              ),
            ],
            onChanged: _isLoading
                ? null
                : (value) => setState(() => _webdavVendor = value ?? 'other'),
          ),
        );
        addField(_usernameCtrl, 'username', 'Username (optional)');
        addField(
          _backendPasswordCtrl,
          'password',
          'Password (optional)',
          secret: true,
        );
        break;
    }
    return fields;
  }

  Future<void> _onConnect() async {
    final customClientId = _customClientIdCtrl.text.trim();
    final customClientSecret = _customClientSecretCtrl.text.trim();

    if (_ownApp) {
      final needsSecret = ownStorageAppNeedsSecret(widget.provider);
      final missing = customClientId.isEmpty
          ? customClientSecret.isNotEmpty || _savedClientId == null
                ? 'Enter the client ID of your app'
                : null
          : needsSecret && customClientSecret.isEmpty
          ? 'Enter the client secret of your app'
          : null;
      if (missing != null) {
        showToneToast(context, message: missing, type: ToneToastType.warning);
        return;
      }
    }

    setState(() => _isLoading = true);
    var connectionStarted = false;

    try {
      StaticConnectionConfig? staticConfig;
      Map<String, String>? staticRcloneConfig;
      if (!_signsInInBrowser) {
        staticConfig = StaticConnectionConfig(
          provider: widget.provider,
          host: _hostCtrl.text,
          port: _portCtrl.text,
          username: _usernameCtrl.text,
          password: _backendPasswordCtrl.text,
          domain: _domainCtrl.text,
          url: _urlCtrl.text,
          webdavVendor: _webdavVendor,
          s3Provider: _s3Provider,
          region: _regionCtrl.text,
          accessKey: _accessKeyCtrl.text,
          secretKey: _secretKeyCtrl.text,
          account: _accountCtrl.text,
          key: _b2KeyCtrl.text,
          sftpKeyFile: _sftpKeyFileCtrl.text,
          sftpKeyPassphrase: _sftpKeyPassphraseCtrl.text,
        );
        staticRcloneConfig = staticConfig.toRcloneConfig();
      }

      final notifier = widget.ref.read(connectControllerProvider.notifier);
      if (!mounted) return;

      widget.onAttempt?.call(
        _ProviderAttempt(
          provider: widget.provider,
          ownApp: _ownApp,
          appChosen: _appChosen,
          account: _accountCtrl.text.trim(),
          host: _hostCtrl.text.trim(),
          port: _portCtrl.text.trim(),
          username: _usernameCtrl.text.trim(),
          domain: _domainCtrl.text.trim(),
          url: _urlCtrl.text.trim(),
          webdavVendor: _webdavVendor,
          s3Provider: _s3Provider,
          region: _regionCtrl.text.trim(),
          sftpKeyFile: _sftpKeyFileCtrl.text.trim(),
        ),
      );

      if (!widget.embedded) Navigator.pop(context);
      connectionStarted = true;

      if (!_signsInInBrowser) {
        await notifier.startWithStaticConfig(
          provider: widget.provider,
          rcloneConfig: staticRcloneConfig!,
          displayName: staticConfig!.displayName,
          reconnect: widget.reconnect,
        );
      } else {
        await notifier.startOAuth(
          provider: widget.provider,
          ownApp: _ownApp
              ? (clientId: customClientId, clientSecret: customClientSecret)
              : null,
          reconnect: widget.reconnect,
        );
      }
    } catch (error) {
      debugPrint('[ConnectSheet] start failed: $error');
      if (!connectionStarted) {
        // The sheet is still open, so keep the correction in place instead of
        // replacing the form with an error overlay.
        if (!mounted) return;
        setState(() => _isLoading = false);
        final message = error is FormatException
            ? error.message
            : uiErrorMessage(
                error,
                fallback: 'Check the connection details and try again.',
              );
        showToneToast(context, message: message, type: ToneToastType.error);
        return;
      }
      widget.onStartFailed?.call(error);
    }
  }
}

// ── Progress overlay ────────────────────────────────────────────────────────────

class _ConnectOverlay extends StatelessWidget {
  final ConnectProgressState status;
  final Object? error;
  final String provider;
  final VoidCallback? onRetry;
  final VoidCallback? onUseThisDevice;
  final VoidCallback? onClose;

  const _ConnectOverlay({
    required this.status,
    required this.error,
    this.provider = '',
    this.onRetry,
    this.onUseThisDevice,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final content = error != null
        ? _errorContent(context)
        : status.step == ConnectStep.done
        ? ToneEmptyState(
            subject: ToneIllustrationSubject.done,
            // A new storage has no backup yet; the next page makes it.
            title: status.resultConnectionId == null
                ? status.title
                : 'Connected!',
            body: status.resultConnectionId == null
                ? status.detail
                : 'This storage is ready. Next, choose where the backup goes.',
          )
        : _progressContent(context);
    final topPad = error != null
        ? 186.0
        : status.step == ConnectStep.done
        ? 206.0
        : 0.0;
    return ColoredBox(
      color: mono.canvas,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: topPad),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _progressContent(BuildContext context) {
    final stageProvider = provider.isEmpty ? status.provider : provider;
    final stages = _connectStagesFor(stageProvider);
    final stage = _connectStageFor(status.step, stageProvider);
    final current = stage < 1 ? 1 : stage.clamp(1, stages.length);
    final active = (current - 1).clamp(0, stages.length - 1);
    final fraction = current / stages.length;
    return AccessibleStatus(
      message: '${status.title}. ${status.detail}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ToneSteps(count: stages.length, active: active, role: ToneRole.cloud),
          const SizedBox(height: 24),
          const Center(
            child: ToneIllustration(ToneIllustrationSubject.connect, size: 200),
          ),
          const SizedBox(height: 16),
          Text(
            status.title,
            textAlign: TextAlign.center,
            style: context.toneSheetTitle,
          ),
          const SizedBox(height: 34),
          Text(
            status.detail,
            textAlign: TextAlign.center,
            style: context.toneBody,
          ),
          const SizedBox(height: 36),
          ToneProgressBar(
            value: fraction.clamp(0.0, 1.0),
            role: ToneRole.cloud,
          ),
          const SizedBox(height: 12),
          Text(
            'Step $current of ${stages.length}',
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
          const SizedBox(height: 28),
          if (onClose != null)
            Center(
              child: SizedBox(
                width: 160,
                child: ToneButton(
                  label: 'Cancel',
                  kind: ToneButtonKind.quiet,
                  expand: true,
                  onPressed: onClose,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _errorContent(BuildContext context) {
    final copy = connectErrorCopy(
      error,
      providerLabel: _connectProviderLabel(provider),
    );
    return AccessibleStatus(
      message: '${copy.title}. ${copy.body}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ToneEmptyState(
            subject: ToneIllustrationSubject.error,
            title: copy.title,
            body: copy.body,
            actionLabel: onRetry == null ? null : 'Try Again',
            actionIcon: onRetry == null ? null : 'refresh-cw',
            onAction: onRetry,
          ),
          if (onUseThisDevice != null) ...[
            const SizedBox(height: 12),
            ToneButton(
              label: 'Use this device instead',
              kind: ToneButtonKind.secondary,
              expand: true,
              onPressed: onUseThisDevice,
            ),
          ],
          if (onClose != null) ...[
            const SizedBox(height: 8),
            ToneButton(
              label: 'Close',
              kind: ToneButtonKind.quiet,
              expand: true,
              onPressed: onClose,
            ),
          ],
        ],
      ),
    );
  }
}

/// One-based stage for the timeline, matching `_connectStagesFor`.
int _connectStageFor(ConnectStep step, String provider) {
  if (!_isOAuthProvider(provider)) {
    return switch (step) {
      ConnectStep.savingConnection || ConnectStep.done => 2,
      _ => 1,
    };
  }
  return switch (step) {
    ConnectStep.idle => 0,
    ConnectStep.connecting || ConnectStep.launching => 1,
    ConnectStep.waitingForBrowser => 2,
    ConnectStep.exchangingToken => 3,
    ConnectStep.fetchingCloudMetadata => 4,
    ConnectStep.creatingRemoteConfig => 5,
    ConnectStep.verifyingAccess => 6,
    ConnectStep.savingConnection || ConnectStep.done => 9,
  };
}

List<String> _connectStagesFor(String provider) {
  if (!_isOAuthProvider(provider)) {
    return const ['Check the connection', 'Save the connection'];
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

const _s3Providers = <ToneSelectOption<String>>[
  ToneSelectOption(value: 'AWS', label: 'Amazon S3'),
  ToneSelectOption(value: 'Minio', label: 'MinIO'),
  ToneSelectOption(value: 'Ceph', label: 'Ceph'),
  ToneSelectOption(value: 'Wasabi', label: 'Wasabi'),
  ToneSelectOption(value: 'Other', label: 'Other compatible'),
];

String? _connectProviderLabel(String provider) {
  return switch (provider) {
    'google' => 'Google Drive',
    'onedrive' => 'Microsoft OneDrive',
    'dropbox' => 'Dropbox',
    'cloudflare' => 'Cloudflare R2',
    's3' => 'S3-compatible storage',
    'b2' => 'Backblaze B2',
    'sftp' => 'SFTP',
    'smb' => 'SMB',
    'webdav' => 'WebDAV',
    _ => null,
  };
}
