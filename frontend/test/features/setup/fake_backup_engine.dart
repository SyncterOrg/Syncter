import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ffi/storage_login.dart';

/// The engine calls that sign a storage in and set a backup up. What the
/// engine would keep is in [logins], [keys] and [settings].
class FakeBackupEngine extends Fake implements FFIRepository {
  /// Login token to the config and workspace it was registered with.
  final logins = <String, ({Map<String, String> config, String workspaceId})>{};

  /// Remotes whose login was replaced on purpose.
  final reconnected = <String>[];

  /// Backup id to the key that was typed for it.
  final keys = <String, ({String secret, String workspaceId})>{};

  /// Backup id to its settings.
  final settings = <String, Map<String, dynamic>>{};

  /// Remote and path of every backup created.
  final created = <(String, String)>[];

  Object? initError;
  Object? checkError;
  Object? settingsError;

  /// Holds the calls that a test wants to keep running.
  Completer<void>? holdLogin;
  Completer<void>? holdInit;
  Completer<void>? holdCheck;

  @override
  Future<String> registerRemote(
    String remoteName,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async {
    if (reconnect) reconnected.add(remoteName);
    final token = 'login-$remoteName';
    logins[token] = (config: config, workspaceId: workspaceId);
    return storedLoginConfigJson(token: token, display: config);
  }

  /// The logins made with an own app, by token.
  final ownAppLogins = <String>{};

  @override
  Future<({String clientId, String workspaceId, bool used})> ownStorageApp(
    String provider, {
    String workspaceId = '',
    String? login,
  }) async => (
    clientId: ownAppLogins.isEmpty ? '' : '1234...com',
    workspaceId: workspaceId,
    used: ownAppLogins.contains(login),
  );

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async => holdLogin?.future;

  @override
  Future<void> forgetStorageLogin(String token) async => logins.remove(token);

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> value,
  ) async {
    if (settingsError != null) throw settingsError!;
    settings[backupId] = value;
  }

  @override
  Future<void> deleteBackupSettings(
    String backupId, {
    required bool forgetKey,
  }) async {
    settings.remove(backupId);
    if (forgetKey) keys.remove(backupId);
  }

  @override
  Future<List<Map<String, dynamic>>> listBackupSettings() async => [
    for (final MapEntry(:key, :value) in settings.entries)
      {'id': key, 'workspaceId': value['workspaceId'] ?? ''},
  ];

  @override
  Future<void> initRepository(
    String remote,
    String path,
    String backupId,
  ) async {
    await holdInit?.future;
    if (initError != null) throw initError!;
    created.add((remote, path));
  }

  @override
  Future<void> connectBackupKey({
    required String backupId,
    required String password,
    String workspaceId = '',
  }) async {
    keys[backupId] = (secret: password, workspaceId: workspaceId);
  }

  @override
  Future<FFIRepository> connectedHandle(
    String remote,
    String path, {
    String? serializedRemoteConfig,
  }) async => this;

  @override
  Future<Map<String, dynamic>> check(
    String backupId, {
    bool readData = false,
  }) async {
    await holdCheck?.future;
    if (checkError != null) throw checkError!;
    return const {};
  }
}
