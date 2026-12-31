import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/ffi/storage_login.dart';
import '../../../core/oauth/oauth_constants.dart';
import '../../../core/oauth/oauth_loopback_server.dart';
import '../../../core/platform/sign_in_sheet.dart';
import '../../account/application/workspace_providers.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../setup/data/engine_cloud_folders.dart';
import '../../setup/data/oauth_service.dart';
import '../../setup/data/pending_oauth_session_service.dart';
import '../data/connection_service.dart';
import '../domain/connection.dart';

part 'connect_controller.g.dart';

// ============================================================================
// STATE
// ============================================================================

enum ConnectStep {
  idle,
  connecting,
  launching,
  waitingForBrowser,
  exchangingToken,
  fetchingCloudMetadata,
  creatingRemoteConfig,
  verifyingAccess,
  savingConnection,
  done,
}

class ConnectProgressState {
  final ConnectStep step;
  final String provider;
  final String title;
  final String detail;
  final String? resultConnectionId;

  const ConnectProgressState({
    required this.step,
    required this.provider,
    required this.title,
    required this.detail,
    this.resultConnectionId,
  });

  const ConnectProgressState.idle()
    : step = ConnectStep.idle,
      provider = '',
      title = '',
      detail = '',
      resultConnectionId = null;
}

// ============================================================================
// CONTROLLER
// ============================================================================

/// Connects a new storage, or signs a backup in to its storage again when a
/// call names the backup to `reconnect`.
@riverpod
class ConnectController extends _$ConnectController {
  StreamSubscription<Uri>? _linkSub;
  OAuthLoopbackServer? _loopbackServer;
  bool _sheetOpen = false;

  /// Counts the attempts. Every step carries the number of its own attempt and
  /// stops when another one is current: the person cancelled, started again or
  /// left the screen.
  int _attempt = 0;
  String _provider = '';

  void _log(String message) {
    debugPrint('[ConnectController] $message');
  }

  @override
  AsyncValue<ConnectProgressState> build() {
    ref.onDispose(() {
      _attempt++;
      _linkSub?.cancel();
      _loopbackServer?.close();
      _closeSheet();
    });
    return const AsyncData(ConnectProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // Public API: sign in at the provider, in the browser
  // --------------------------------------------------------------------------

  /// The person's own app saved for [provider], by a shortened client ID that is
  /// empty without one. `used` says whether [reconnect] signed in with it.
  Future<({String clientId, String workspaceId, bool used})> ownApp(
    String provider, {
    RepositoryConfig? reconnect,
  }) async {
    final engine = ref.read(ffiRepositoryProvider);
    return engine.ownStorageApp(
      provider,
      workspaceId: reconnect == null
          ? ref.read(activeSpaceProvider)
          : await _workspaceOf(engine, reconnect.id),
      login: storageLoginTokenOf(reconnect?.rcloneConfig),
    );
  }

  /// Signs in with [ownApp], whose empty client ID means the saved one, else with
  /// Syncter's app. [sameApp] keeps the kind of app [reconnect] signed in with:
  /// another one may not see the files of the backup.
  ///
  /// False when the person closed the sign-in sheet of an iPhone.
  Future<bool> startOAuth({
    required String provider,
    ({String clientId, String clientSecret})? ownApp,
    bool sameApp = false,
    RepositoryConfig? reconnect,
  }) async {
    _log('startOAuth provider=$provider reconnect=${reconnect != null}');
    final attempt = _begin(provider);
    final name = _providerDisplayName(provider);
    _show(
      attempt,
      ConnectStep.connecting,
      title: reconnect == null ? 'Connecting to $name' : 'Reconnecting $name',
      detail: reconnect == null
          ? 'Preparing the secure sign-in flow. Your browser will open shortly.'
          : 'Preparing a secure re-authorization flow. Your browser will open shortly.',
    );
    _show(
      attempt,
      ConnectStep.launching,
      title: 'Preparing secure sign-in',
      detail: 'Opening the provider authorization page and setting up the callback.',
    );

    try {
      final service = ref.read(oAuthServiceProvider);
      final sessions = ref.read(pendingOAuthSessionServiceProvider);
      final loopback = OAuthService.usesLoopbackCallback(provider);
      String? sentState;
      OwnAppSignIn? own;
      Future<void> onAnswer(Uri answer) => _finishOAuth(
        attempt,
        provider,
        answer,
        sentState: sentState,
        own: own,
        reconnect: reconnect,
      );

      OwnStorageApp? app;
      if (ownApp != null || sameApp) {
        final saved = await this.ownApp(provider, reconnect: reconnect);
        if (attempt != _attempt) return true;
        if (ownApp != null || saved.used) {
          app = (
            clientId: ownApp?.clientId ?? '',
            clientSecret: ownApp?.clientSecret ?? '',
            workspaceId: saved.workspaceId,
          );
        }
      }

      int? loopbackPort;
      var answered = false;
      if (loopback) {
        final server = await startOAuthLoopbackServer(
          callbackPath: OAuthConstants.localhostCallbackPath,
          onCallback: (answer) async {
            // The query holds the authorization code: log the path only.
            _log('Loopback callback received path=${answer.path}');
            _closeLoopbackServer();
            answered = true;
            _closeSheet();
            unawaited(onAnswer(answer));
          },
          preferredPorts: OAuthConstants.loopbackPortsForProvider(provider),
          // Google takes any port from an own app of the type "Desktop app".
          allowFallbackPort:
              app != null ||
              !OAuthConstants.requiresRegisteredLoopbackPort(provider),
        );
        if (attempt != _attempt) {
          unawaited(server.close());
          return true;
        }
        _loopbackServer = server;
        loopbackPort = server.port;
      }

      final auth = await service.buildAuthUrl(
        provider,
        loopbackPort: loopbackPort,
        ownApp: app,
      );
      if (attempt != _attempt) return true;
      sentState = auth.state;
      own = auth.own;

      if (kIsWeb) {
        await sessions.save(
          PendingOAuthSession(
            provider: provider,
            reconnectRepositoryId: reconnect?.id,
            own: own,
            state: auth.state,
            startedAt: DateTime.now(),
          ),
        );
      }

      _sheetOpen = hasSignInSheet;
      final sheet = _sheetOpen ? openSignInSheet(auth.url) : null;
      if (sheet == null &&
          !await launchUrl(
            Uri.parse(auth.url),
            mode: LaunchMode.externalApplication,
          )) {
        throw Exception('Could not open browser');
      }
      if (attempt != _attempt) return true;

      _show(
        attempt,
        ConnectStep.waitingForBrowser,
        title: reconnect == null
            ? 'Waiting for browser sign-in'
            : 'Waiting for browser re-authorization',
        detail: 'Finish authorizing $name in your browser.',
      );
      if (sheet != null) {
        final answer = await sheet;
        // A sheet that closes with no answer was closed by the person, or here
        // after the answer came to the port.
        if (attempt != _attempt || answered) return true;
        _sheetOpen = false;
        if (answer == null) {
          cancel();
          return false;
        }
        await onAnswer(answer);
        return true;
      }
      if (!loopback && !kIsWeb) _listenForDeepLink(attempt, onAnswer);
    } catch (error, stackTrace) {
      _log('startOAuth failed for provider=$provider error=$error');
      _fail(attempt, error, stackTrace);
    }
    return true;
  }

  /// Finishes a sign-in that left the page: [answer] is the address the
  /// provider sent the browser back to, [reconnect] the backup the sign-in was
  /// started for.
  Future<void> resumeFromWebCallback(
    Uri answer, {
    RepositoryConfig? reconnect,
  }) async {
    final sessions = ref.read(pendingOAuthSessionServiceProvider);
    final attempt = _begin('');
    try {
      final pending = await sessions.load();
      // The answer is used once: a reload must not send its code again.
      await sessions.clear();
      if (pending == null || attempt != _attempt) return;
      if (pending.expired) {
        throw Exception('Storage sign-in session expired');
      }
      _provider = pending.provider;
      await _finishOAuth(
        attempt,
        pending.provider,
        answer,
        sentState: pending.state,
        own: pending.own,
        reconnect: reconnect,
      );
    } catch (error, stackTrace) {
      _fail(attempt, error, stackTrace);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: a login the person typed
  // --------------------------------------------------------------------------

  Future<void> startWithStaticConfig({
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
    RepositoryConfig? reconnect,
  }) async {
    final attempt = _begin(provider);
    try {
      if (reconnect == null) {
        await _connect(
          attempt,
          provider: provider,
          rcloneConfig: rcloneConfig,
          displayName: displayName,
        );
      } else {
        await _reconnect(attempt, reconnect, rcloneConfig);
      }
    } catch (error, stackTrace) {
      _log('typed login failed for provider=$provider error=$error');
      if (attempt != _attempt) return;
      // The form answers this one itself, with its fields kept.
      if (error is FfiException && error.code == 'LOCAL_NETWORK_DENIED') {
        rethrow;
      }
      _fail(attempt, error, stackTrace);
    }
  }

  // --------------------------------------------------------------------------
  // Public API: cancel
  // --------------------------------------------------------------------------

  void cancel() {
    if (kIsWeb) {
      unawaited(ref.read(pendingOAuthSessionServiceProvider).clear());
    }
    _begin('');
    state = const AsyncData(ConnectProgressState.idle());
  }

  // --------------------------------------------------------------------------
  // The provider's answer
  // --------------------------------------------------------------------------

  void _listenForDeepLink(int attempt, Future<void> Function(Uri) onAnswer) {
    _linkSub?.cancel();
    _linkSub = AppLinks().uriLinkStream.listen(
      (answer) {
        // The query holds the authorization code: log scheme and path only.
        _log(
          'Deep link received ${answer.scheme}://${answer.host}${answer.path}',
        );
        if (!OAuthConstants.isNativeCallback(answer)) return;
        _linkSub?.cancel();
        _linkSub = null;
        unawaited(onAnswer(answer));
      },
      onError: (Object error, StackTrace stackTrace) =>
          _fail(attempt, error, stackTrace),
    );
  }

  void _closeSheet() {
    if (!_sheetOpen) return;
    _sheetOpen = false;
    unawaited(closeSignInSheet());
  }

  void _closeLoopbackServer() {
    final server = _loopbackServer;
    _loopbackServer = null;
    if (server != null) unawaited(server.close());
  }

  /// The code and state in [answer], which must belong to the sign-in that sent
  /// [sentState].
  ({String code, String state}) _codeFrom(Uri answer, String? sentState) {
    final query = answer.queryParameters;
    final error = query['error'];
    if (error != null) {
      throw Exception(
        'OAuth error from provider: $error '
        '(${query['error_description'] ?? ''})',
      );
    }
    final returnedState = query['state'] ?? '';
    final code = query['code'] ?? '';
    if (returnedState != sentState) {
      throw Exception('OAuth state mismatch — possible CSRF attempt');
    }
    if (returnedState.isEmpty || code.isEmpty) {
      throw Exception('OAuth callback missing authorization state or code');
    }
    return (code: code, state: returnedState);
  }

  Future<void> _finishOAuth(
    int attempt,
    String provider,
    Uri answer, {
    String? sentState,
    OwnAppSignIn? own,
    RepositoryConfig? reconnect,
  }) async {
    if (attempt != _attempt) return;
    try {
      final service = ref.read(oAuthServiceProvider);
      final (:code, state: returnedState) = _codeFrom(answer, sentState);
      _show(
        attempt,
        ConnectStep.exchangingToken,
        title: 'Getting cloud credentials',
        detail: 'Exchanging the authorization code for cloud access tokens.',
      );
      final tokens = await service.exchangeCode(
        provider: provider,
        code: code,
        state: returnedState,
        own: own,
      );
      if (attempt != _attempt) return;

      final name = _providerDisplayName(provider);
      if (provider == 'onedrive') {
        _show(
          attempt,
          ConnectStep.fetchingCloudMetadata,
          title: 'Reading OneDrive details',
          detail: 'Loading drive metadata for the OneDrive connection.',
        );
      }
      final config = await service.loginConfig(
        provider,
        tokens,
        existing: storageLoginDisplayOf(reconnect?.rcloneConfig),
      );
      if (attempt != _attempt) return;
      _show(
        attempt,
        ConnectStep.creatingRemoteConfig,
        title: 'Preparing $name connection',
        detail: 'Building the local connection profile for $name.',
      );

      if (reconnect == null) {
        await _connect(
          attempt,
          provider: provider,
          rcloneConfig: config,
          displayName: provider == 'onedrive' ? 'Microsoft OneDrive' : name,
          tokenExpiresAt: tokens.expiresAt,
          workspaceId: own?.workspaceId,
        );
      } else {
        await _reconnect(attempt, reconnect, config);
      }
    } catch (error, stackTrace) {
      _log('sign-in failed for provider=$provider error=$error');
      _fail(attempt, error, stackTrace);
    }
  }

  // --------------------------------------------------------------------------
  // Save the login
  // --------------------------------------------------------------------------

  /// Stores a new login, tries it once and saves the connection. A login that
  /// does not work, or that the person gave up, is forgotten again.
  Future<void> _connect(
    int attempt, {
    required String provider,
    required Map<String, String> rcloneConfig,
    required String displayName,
    DateTime? tokenExpiresAt,
    String? workspaceId,
  }) async {
    final repository = ref.read(ffiRepositoryProvider);
    final folders = ref.read(engineCloudFoldersProvider);
    final connections = ref.read(connectionServiceProvider);
    // The connection's remote is named after the connection, so two servers of
    // the same kind never share a login.
    final id = const Uuid().v4();

    _show(
      attempt,
      ConnectStep.verifyingAccess,
      title: 'Checking the connection',
      detail: 'Opening $displayName once before it is saved.',
    );
    // The engine keeps the login; the row keeps its token and display fields
    // only. A login made while a workspace is shown lives in that workspace, and
    // one made with an own app in the space that keeps the app.
    final storedConfig = await repository.registerRemote(
      id,
      rcloneConfig,
      workspaceId: workspaceId ?? ref.read(activeSpaceProvider),
    );
    var saved = false;
    try {
      if (attempt == _attempt) await folders.checkAccess(id);
      if (attempt != _attempt) return;

      _show(
        attempt,
        ConnectStep.savingConnection,
        title: 'Saving connection',
        detail: 'Storing the cloud connection profile.',
      );
      final now = DateTime.now();
      await connections.addOrUpdateConnection(
        Connection(
          id: id,
          provider: provider,
          displayName: displayName,
          rcloneConfig: storedConfig,
          tokenExpiresAt: tokenExpiresAt,
          createdAt: now,
          updatedAt: now,
        ),
      );
      saved = true;
    } finally {
      if (!saved) await _forgetLogin(repository, storedConfig);
    }
    _show(
      attempt,
      ConnectStep.done,
      title: 'Connected',
      detail: '$displayName is connected and ready.',
      resultConnectionId: id,
    );
  }

  Future<void> _forgetLogin(
    FFIRepository repository,
    String storedConfig,
  ) async {
    final token = storageLoginTokenOf(storedConfig);
    if (token == null) return;
    try {
      await repository.forgetStorageLogin(token);
    } on Object catch (error) {
      _log('forget unused login failed: $error');
    }
  }

  /// Replaces the login of [backup] and opens the backup with it.
  Future<void> _reconnect(
    int attempt,
    RepositoryConfig backup,
    Map<String, String> rcloneConfig,
  ) async {
    final repository = ref.read(ffiRepositoryProvider);
    final sessions = ref.read(selectedRepositorySessionFacadeProvider);
    final backups = ref.read(repositoryConfigServiceProvider);

    _show(
      attempt,
      ConnectStep.verifyingAccess,
      title: 'Verifying backup access',
      detail: 'Opening the existing backup with the new sign-in.',
    );
    final workspaceId = await _workspaceOf(repository, backup.id);
    // The new login opens the backup under a name of its own first. The stored
    // one serves every device until then, so a wrong account breaks nothing.
    final trialName = const Uuid().v4();
    final trial = await repository.registerRemote(
      trialName,
      rcloneConfig,
      workspaceId: workspaceId,
    );
    try {
      if (attempt != _attempt) return;
      final session = await sessions.connectRepository(
        backup.copyWith(remoteName: trialName, rcloneConfig: trial),
        serializedRemoteConfig: trial,
      );
      await session.ffiRepository.check(backup.id);
    } finally {
      await _forgetLogin(repository, trial);
    }
    if (attempt != _attempt) return;

    _show(
      attempt,
      ConnectStep.savingConnection,
      title: 'Saving existing backup',
      detail: 'The existing backup was verified and is being stored locally.',
    );
    final storedConfig = await repository.registerRemote(
      backup.remoteName.trim(),
      rcloneConfig,
      workspaceId: workspaceId,
      reconnect: true,
    );
    await backups.updateRepository(
      backup.id,
      (row) => row.copyWith(rcloneConfig: storedConfig),
    );
    await sessions.connectRepository(
      backup,
      serializedRemoteConfig: storedConfig,
    );
    _show(
      attempt,
      ConnectStep.done,
      title: 'Cloud account reconnected',
      detail: 'The cloud account was reconnected. You can continue on the same repository.',
    );
  }

  /// The workspace a backup belongs to, `''` for Personal. Its login must stay
  /// in that space, whatever space this device shows now.
  Future<String> _workspaceOf(FFIRepository repository, String backupId) async {
    for (final row in await repository.listBackupSettings()) {
      if (row['id'] == backupId) return (row['workspaceId'] ?? '').toString();
    }
    return '';
  }

  // --------------------------------------------------------------------------
  // Helpers
  // --------------------------------------------------------------------------

  String _providerDisplayName(String provider) {
    return switch (provider) {
      'google' => 'Google Drive',
      'onedrive' => 'OneDrive',
      'dropbox' => 'Dropbox',
      _ => provider,
    };
  }

  /// Ends the attempt before and returns the number of the new one.
  int _begin(String provider) {
    _linkSub?.cancel();
    _linkSub = null;
    _closeLoopbackServer();
    _closeSheet();
    _provider = provider;
    return ++_attempt;
  }

  void _fail(int attempt, Object error, StackTrace stackTrace) {
    if (attempt != _attempt) return;
    _closeLoopbackServer();
    state = AsyncError(error, stackTrace);
  }

  void _show(
    int attempt,
    ConnectStep step, {
    required String title,
    required String detail,
    String? resultConnectionId,
  }) {
    if (attempt != _attempt) return;
    state = AsyncData(
      ConnectProgressState(
        step: step,
        provider: _provider,
        title: title,
        detail: detail,
        resultConnectionId: resultConnectionId,
      ),
    );
  }
}
