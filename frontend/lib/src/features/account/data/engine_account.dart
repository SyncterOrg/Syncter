import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/bridge_platform.dart';
import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../../auth/data/sync_client_service.dart';
import 'workspace_admin_models.dart';

part 'engine_account.g.dart';

typedef AccountCall = Future<Map<String, dynamic>> Function(
  String export,
  Map<String, dynamic> input,
);

/// The account exports of the engine. The engine keeps every secret: this
/// wrapper sends passwords, codes and recovery keys in and gets only the
/// non-secret results back. Nothing here logs an input.
/// Web only: the browser's non-secret device id. The server uses it to
/// recognise a returning browser. Desktop and phones keep none.
abstract interface class WebDeviceIdStore {
  Future<String?> read();
  Future<void> write(String deviceId);
}

/// Keeps the web device id in the app's ordinary local settings.
class DatabaseWebDeviceIdStore implements WebDeviceIdStore {
  DatabaseWebDeviceIdStore(this._database);

  static const _key = 'account_web_device_id';

  final AppDatabase _database;

  @override
  Future<String?> read() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_key))).getSingleOrNull();
    final value = row?.value.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Future<void> write(String deviceId) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: _key, value: deviceId),
        );
  }
}

class EngineAccount {
  EngineAccount({
    required Future<String> Function() serverUrl,
    required this.platform,
    AccountCall? call,
    WebDeviceIdStore? webDeviceIds,
  }) : _serverUrl = serverUrl,
       _call = call ?? FFIBridge.accountCall,
       _webDeviceIds = webDeviceIds;

  final Future<String> Function() _serverUrl;
  final AccountCall _call;
  final WebDeviceIdStore? _webDeviceIds;
  final StreamController<void> _sessionEnds =
      StreamController<void>.broadcast();

  /// The engine's platform name: `macos`, `windows`, `linux`, `android`,
  /// `ios` or `web`.
  final String platform;

  /// Fires for each answer that says this device's session is over
  /// (`session_ended`, `device_wipe_required`). [status] tells whether the keys
  /// are still here. The answer's caller still gets the error.
  Stream<void> get sessionEnds => _sessionEnds.stream;

  void dispose() {
    unawaited(_sessionEnds.close());
  }

  Future<EngineAccountStatus> status() async {
    final data = await _run('AccountStatus', const {});
    return EngineAccountStatus.fromJson(data);
  }

  /// Creates the account on the server and sends the email code. Requires an
  /// open vault.
  Future<void> signUp({
    required String email,
    required String password,
    required String deviceName,
  }) async {
    final data = await _run('AccountSignUp', {
      'email': email,
      'accountPassword': password,
      'deviceName': deviceName,
      'platform': platform,
      'serverUrl': await _serverUrl(),
    });
    await _keepWebDeviceId(data);
  }

  Future<bool> resendCode() async {
    final data = await _run('AccountResendCode', const {});
    return data['emailCodeSent'] == true;
  }

  /// Confirms the email code and finishes setup. Returns the recovery key the
  /// first time it is made, or null when the account already had one.
  Future<String?> confirmEmail(String code) async {
    final data = await _run('AccountConfirmEmail', {'code': code});
    return data['recoveryKey'] as String?;
  }

  Future<AccountSignInStep> signIn({
    required String email,
    required String password,
    required String deviceName,
  }) async {
    final deviceId = await _webDeviceIds?.read();
    final data = await _run('AccountSignIn', {
      'email': email,
      'accountPassword': password,
      'deviceName': deviceName,
      'platform': platform,
      'serverUrl': await _serverUrl(),
      if (deviceId != null) 'deviceId': deviceId,
    });
    await _keepWebDeviceId(data);
    return AccountSignInStep.fromJson(data);
  }

  Future<AccountSignInStep> signInMfa({
    required String code,
    required String method,
  }) async {
    final data = await _run('AccountSignInMFA', {
      'code': code,
      'method': method,
    });
    await _keepWebDeviceId(data);
    return AccountSignInStep.fromJson(data);
  }

  /// Asks the other devices to approve this sign-in. Returns the number to show
  /// here; the same number shows on the device that approves.
  Future<({String number, int expiresIn})> signInTapRequest() async {
    final data = await _run('AccountSignInRequestTap', const {});
    return (
      number: data['number']?.toString() ?? '',
      expiresIn: (data['expiresIn'] as num?)?.toInt() ?? 120,
    );
  }

  /// `waiting`, `approved`, `denied` or `expired`.
  Future<String> signInTapStatus() async {
    final data = await _run('AccountSignInTapStatus', const {});
    return data['status'] as String? ?? '';
  }

  /// Finishes a sign-in that another device approved. Sends no code.
  Future<AccountSignInStep> signInTapApproved() async {
    final data = await _run('AccountSignInMFA', {'method': 'device'});
    await _keepWebDeviceId(data);
    return AccountSignInStep.fromJson(data);
  }

  /// The account's two-step methods. Needs a session.
  Future<EngineTwoStepStatus> twoStepStatus() async {
    final data = await _run('AccountTwoStepStatus', const {});
    return EngineTwoStepStatus.fromJson(data);
  }

  /// A new authenticator key. The key is shown once on the screen that asked
  /// for it; nothing keeps it. [code] is from a second step that is on: the
  /// server answers `second_step_required` when one is and [code] is missing.
  Future<TwoStepAppSetup> twoStepAppSetup({String? code}) async {
    final data = await _run('AccountTwoStepAppSetup', {'code': ?code});
    return TwoStepAppSetup(
      secret: data['secret'] as String? ?? '',
      otpauthUrl: data['otpauthUrl'] as String? ?? '',
    );
  }

  Future<void> twoStepAppEnable(String code) async {
    await _run('AccountTwoStepAppEnable', {'code': code});
  }

  Future<void> twoStepAppDisable(String code) async {
    await _run('AccountTwoStepAppDisable', {'code': code});
  }

  /// Sends the email code. One send per 60 seconds on the server.
  Future<int> twoStepEmailSend() async {
    final data = await _run('AccountTwoStepEmailSend', const {});
    return (data['expiresIn'] as num?)?.toInt() ?? 600;
  }

  Future<void> twoStepEmailEnable(String code) async {
    await _run('AccountTwoStepEmailEnable', {'code': code});
  }

  Future<void> twoStepEmailDisable(String code) async {
    await _run('AccountTwoStepEmailDisable', {'code': code});
  }

  /// Turns on "Tap on another device". Fails with `second_device_required`
  /// when no other device is signed in. [code] is as in [twoStepAppSetup].
  Future<void> twoStepDeviceEnable({String? code}) async {
    await _run('AccountTwoStepDeviceEnable', {'code': ?code});
  }

  Future<void> twoStepDeviceDisable(String code) async {
    await _run('AccountTwoStepDeviceDisable', {'code': code});
  }

  /// Makes new backup codes. The old codes stop working. Returns the codes
  /// once; nothing keeps them.
  Future<List<String>> twoStepBackupCodes(String code) async {
    final data = await _run('AccountTwoStepBackupCodes', {'code': code});
    return (data['recoveryCodes'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
  }

  /// The account's passkeys and security keys, without secrets.
  Future<List<AccountPasskey>> passkeyList() async {
    final data = await _run('AccountPasskeyList', const {});
    return [
      for (final item in data['passkeys'] as List<dynamic>? ?? const [])
        if (item is Map<String, dynamic>) AccountPasskey.fromJson(item),
    ];
  }

  /// Starts a passkey or security key (`passkey` or `security_key`). Returns
  /// the WebAuthn options the platform prompt takes. [code] is as in
  /// [twoStepAppSetup].
  Future<Map<String, dynamic>> passkeyRegisterBegin({
    required String kind,
    required String name,
    String? code,
  }) async {
    final data = await _run('AccountPasskeyRegisterBegin', {
      'kind': kind,
      'name': name,
      'code': ?code,
    });
    return _options(data);
  }

  /// Finishes a registration with the platform's answer.
  Future<AccountPasskeyRegistered> passkeyRegisterFinish(
    Map<String, dynamic> credential,
  ) async {
    final data = await _run('AccountPasskeyRegisterFinish', {
      'credential': credential,
    });
    return AccountPasskeyRegistered(
      passkey: AccountPasskey.fromJson(
        Map<String, dynamic>.from(data['passkey'] as Map? ?? const {}),
      ),
      prfSupported: data['prfSupported'] == true,
    );
  }

  /// Ends a passkey step the person closed. The engine drops the pending
  /// ceremony; an already-cleared ceremony is not an error.
  Future<void> passkeyCancel(String export) async {
    try {
      await _run(export, const {'cancelled': true});
    } on FfiException catch (error) {
      if (error.code != 'passkey_cancelled') rethrow;
    }
  }

  Future<AccountPasskey> passkeyRename(String id, String name) async {
    final data = await _run('AccountPasskeyRename', {'id': id, 'name': name});
    return AccountPasskey.fromJson(
      Map<String, dynamic>.from(data['passkey'] as Map? ?? const {}),
    );
  }

  /// Removes a passkey. [code] is any two-step code of the account.
  Future<void> passkeyRemove(String id, {required String code}) async {
    await _run('AccountPasskeyRemove', {'id': id, 'code': code});
  }

  /// Starts opening the account keys with a passkey that has a key copy.
  Future<Map<String, dynamic>> passkeyUnlockBegin() async {
    return _options(await _run('AccountPasskeyUnlockBegin', const {}));
  }

  Future<bool> passkeyUnlockFinish(Map<String, dynamic> credential) async {
    final data = await _run('AccountPasskeyUnlockFinish', {
      'credential': credential,
    });
    return data['bundleOpen'] == true;
  }

  /// Starts the sign-in's second step with a passkey.
  Future<Map<String, dynamic>> signInPasskeyBegin() async {
    return _options(await _run('AccountSignInPasskeyBegin', const {}));
  }

  Future<AccountSignInStep> signInPasskeyFinish(
    Map<String, dynamic> credential,
  ) async {
    final data = await _run('AccountSignInPasskeyFinish', {
      'credential': credential,
    });
    await _keepWebDeviceId(data);
    return AccountSignInStep.fromJson(data);
  }

  Map<String, dynamic> _options(Map<String, dynamic> data) {
    return Map<String, dynamic>.from(data['options'] as Map? ?? const {});
  }

  /// Every sign-in returns a new web device id; the newest one is kept, so
  /// the next sign-in sends it. Nothing else about the session is kept.
  Future<void> _keepWebDeviceId(Map<String, dynamic> data) async {
    final store = _webDeviceIds;
    final deviceId = (data['deviceId'] as String?)?.trim();
    if (store == null || deviceId == null || deviceId.isEmpty) return;
    await store.write(deviceId);
  }

  /// Sends the email code for the sign-in's second step. Needs a pending
  /// sign-in; one send per 60 seconds.
  Future<int> signInEmailCode() async {
    final data = await _run('AccountSignInSendEmailCode', const {});
    return (data['expiresIn'] as num?)?.toInt() ?? 600;
  }

  /// Opens the account keys on this device with the account password. Needs a
  /// session.
  Future<bool> unlockWithPassword(String password) async {
    final data = await _run('AccountUnlockWithPassword', {
      'accountPassword': password,
    });
    return data['bundleOpen'] == true;
  }

  /// Opens the account keys with the recovery key. Needs a session.
  Future<bool> unlockWithRecoveryKey(String recoveryKey) async {
    final data = await _run('AccountUnlockWithRecoveryKey', {
      'recoveryKey': recoveryKey,
    });
    return data['bundleOpen'] == true;
  }

  /// Whether [password] is the account's password, for a check while the keys
  /// are in use. Throws the engine's refusal, `password_wrong` for a wrong one.
  Future<bool> provePassword(String password) =>
      _prove(() => unlockWithPassword(password));

  /// The same check with the recovery key.
  Future<bool> proveRecoveryKey(String recoveryKey) =>
      _prove(() => unlockWithRecoveryKey(recoveryKey));

  /// The engine says yes without a look while the keys are open, so they close
  /// for the check. Backups go on: they read this device's copy.
  Future<bool> _prove(Future<bool> Function() open) async {
    await _run('AccountLock', const {});
    try {
      return await open();
    } on Object {
      try {
        await _run('AccountUnlock', const {});
      } on Object catch (error) {
        debugPrint('[EngineAccount] keys stay closed: ${error.runtimeType}');
      }
      rethrow;
    }
  }

  /// A new device asks a signed-in device to approve it. The number shown here
  /// is the one the approving device must pick.
  Future<AccountApproval> requestApproval() async {
    final data = await _run('AccountRequestApproval', const {});
    return AccountApproval(
      id: data['approvalId'] as String? ?? '',
      number: data['number'] as String? ?? '',
      expiresAt: (data['expiresAt'] as num?)?.toInt() ?? 0,
    );
  }

  Future<AccountApprovalStatus> approvalStatus(String approvalId) async {
    final data = await _run('AccountApprovalStatus', {
      'approvalId': approvalId,
    });
    return AccountApprovalStatus(
      status: data['status'] as String? ?? 'pending',
      bundleOpen: data['bundleOpen'] == true,
    );
  }

  /// Replaces the account's recovery key. Returns the new one, shown once; the
  /// old one stops working.
  Future<String> renewRecoveryKey() async {
    final data = await _run('AccountRenewRecoveryKey', const {});
    return data['recoveryKey'] as String? ?? '';
  }

  /// Records that the person saved the recovery key they were shown.
  Future<void> confirmRecoveryKeySaved() async {
    await _run('AccountConfirmRecoveryKeySaved', const {});
  }

  /// Signs this device out. Used when a new device gives up waiting for its
  /// keys, so the person can sign in again.
  Future<void> signOutThisDevice() async {
    await _run('AccountSignOutThisDevice', const {});
  }

  /// Sends the password reset code. No session needed; the server answers the
  /// same for unknown addresses.
  Future<int> requestPasswordReset(String email) async {
    final data = await _run('AccountRequestPasswordReset', {
      'email': email,
      'serverUrl': await _serverUrl(),
    });
    return (data['expiresIn'] as num?)?.toInt() ?? 600;
  }

  /// Sets a new password after the email code. Does not sign in. Throws
  /// `mfa_required` when a second factor is on and no code was given.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String password,
    String? mfaMethod,
    String? mfaCode,
  }) async {
    await _run('AccountResetPassword', {
      'email': email,
      'code': code,
      'accountPassword': password,
      'mfaMethod': ?mfaMethod,
      'mfaCode': ?mfaCode,
      'serverUrl': await _serverUrl(),
    });
  }

  Future<int> startOverCode() async {
    final data = await _run('AccountStartOverCode', const {});
    return (data['expiresIn'] as num?)?.toInt() ?? 600;
  }

  /// Makes fresh account keys beside the old ones. Returns the recovery key,
  /// shown once.
  Future<String> startOver({
    required String code,
    String? mfaMethod,
    String? mfaCode,
  }) async {
    final data = await _run('AccountStartOver', {
      'code': code,
      'mfaMethod': ?mfaMethod,
      'mfaCode': ?mfaCode,
    });
    return data['recoveryKey'] as String? ?? '';
  }

  /// Checks a recovery key against the keys kept by Start over. Returns how
  /// many backups that older key opens.
  Future<int> tryPreviousRecoveryKey(String recoveryKey) async {
    final data = await _run('AccountTryPreviousRecoveryKey', {
      'recoveryKey': recoveryKey,
    });
    return (data['backupCount'] as num?)?.toInt() ?? 0;
  }

  Future<List<AccountDevice>> listDevices() async {
    final data = await _run('AccountListDevices', const {});
    return (data['devices'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AccountDevice.fromJson)
        .toList(growable: false);
  }

  Future<void> renameDevice(String deviceId, String name) async {
    await _run('AccountRenameDevice', {'deviceId': deviceId, 'name': name});
  }

  /// Signs another device out. The server refuses this device here.
  Future<void> signOutDevice(String deviceId) async {
    await _run('AccountSignOutDevice', {'deviceId': deviceId});
  }

  /// What signing this device out would stop. Read before the confirm sheet.
  Future<SignOutCheck> signOutCheck() async {
    final data = await _run('AccountSignOutCheck', const {});
    return SignOutCheck(
      backupsStopping: (data['backupsStopping'] as num?)?.toInt() ?? 0,
      keysNotMoved: (data['keysNotMoved'] as num?)?.toInt() ?? 0,
    );
  }

  Future<List<AccountAlert>> alertsList() async {
    final data = await _run('AccountAlertsList', const {});
    return (data['alerts'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AccountAlert.fromJson)
        .toList(growable: false);
  }

  /// Marks the given alerts read. Null marks every listed alert.
  Future<void> alertsRead({List<String>? ids}) async {
    await _run('AccountAlertsRead', {'ids': ?ids});
  }

  /// "This wasn't me" on a key handover alert. Signs out the device that
  /// received the keys and gives this device a one-time grant to set a new
  /// password.
  Future<void> handoverNotMe(String handoverId) async {
    await _run('AccountHandoverNotMe', {'handoverId': handoverId});
  }

  /// Sets the new password after "This wasn't me". Needs the grant from
  /// [handoverNotMe].
  Future<void> setPasswordAfterNotMe(String password) async {
    await _run('AccountSetPasswordAfterNotMe', {
      'newAccountPassword': password,
    });
  }

  /// Pending requests from new devices, with the three numbers to show. The
  /// list never says which number is right.
  Future<List<AccountApprovalRequest>> approvalList() async {
    final data = await _run('AccountApprovalList', const {});
    return (data['approvals'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AccountApprovalRequest.fromJson)
        .toList(growable: false);
  }

  /// Approves with the number the person picked, or refuses with
  /// [notMe]. Returns `approved` or `denied`.
  Future<String> approvalRespond({
    required String approvalId,
    String? number,
    bool notMe = false,
  }) async {
    final data = await _run('AccountApprovalRespond', {
      'approvalId': approvalId,
      'number': ?number,
      if (notMe) 'notMe': true,
    });
    return data['status'] as String? ?? '';
  }

  /// Runs the account pass: receives keys, sends handovers and runs the team
  /// work. The engine skips the call when another pass is running. Returns the
  /// backups of workspaces this device no longer belongs to.
  Future<AccountPassResult> pass() async {
    return AccountPassResult.fromJson(await _run('AccountPass', const {}));
  }

  /// Drops the decrypted keys from engine memory. The keys open again with
  /// [unlock] and no password.
  Future<void> lock() async {
    await _run('AccountLock', const {});
  }

  Future<bool> unlock() async {
    final data = await _run('AccountUnlock', const {});
    return data['bundleOpen'] == true;
  }

  /// The access token for the server's account routes. Asked for each request
  /// and never kept: the refresh token stays in the engine. Throws
  /// `NOT_SIGNED_IN` when no session exists.
  Future<String> accessToken() async {
    final data = await _run('AccountAccessToken', const {});
    return data['accessToken'] as String? ?? '';
  }

  /// A synced settings document from the account bundle, or null when none
  /// was written. [key] is one of the document kinds the engine allows.
  Future<Map<String, dynamic>?> documentGet(String key) async {
    final data = await _run('AccountDocumentGet', {'key': key});
    final value = data['value'];
    if (data['exists'] != true || value is! Map) return null;
    return Map<String, dynamic>.from(value);
  }

  /// Writes a synced settings document into the account bundle. The newest
  /// write wins on every device.
  Future<void> documentSet(String key, Map<String, dynamic> value) async {
    await _run('AccountDocumentSet', {'key': key, 'value': value});
  }

  /// The sign-in methods to offer: the server's social providers, then
  /// `company`. An empty list is a server that offers none.
  Future<List<String>> browserProviders() async {
    final data = await _run('AccountBrowserProviders', {
      'serverUrl': await _serverUrl(),
    });
    return (data['providers'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
  }

  /// Starts a browser sign-in and returns the provider's address to open.
  /// [returnTo] is where the browser answers: a loopback address, `syncter://`
  /// on phones, or the web app's return page.
  Future<String> browserSignInStart({
    required String method,
    required String returnTo,
    String? email,
  }) async {
    final deviceId = await _webDeviceIds?.read();
    final data = await _run('AccountBrowserSignInStart', {
      'method': method,
      'returnTo': returnTo,
      'email': ?email,
      'deviceName': accountDeviceName(platform),
      'platform': platform,
      'serverUrl': await _serverUrl(),
      if (deviceId != null) 'deviceId': deviceId,
    });
    return data['authorizationUrl'] as String? ?? '';
  }

  /// Forgets the browser sign-in in progress and its keys.
  Future<void> browserSignInCancel() async {
    await _run('AccountBrowserSignInCancel', const {});
  }

  /// Finishes the browser sign-in with the one-time [code] the browser
  /// brought back, or with the [error] it answered.
  Future<AccountSignInStep> browserSignInFinish({
    String? code,
    String? error,
  }) async {
    final data = await _run('AccountBrowserSignInFinish', {
      'code': ?code,
      'error': ?error,
    });
    await _keepWebDeviceId(data);
    return AccountSignInStep.fromJson(data);
  }

  /// Changes the account password. Needs a session and the password copy;
  /// accounts without a password refuse with `no_password`.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _run('AccountChangePassword', {
      'accountPassword': currentPassword,
      'newAccountPassword': newPassword,
    });
  }

  /// What deleting the account would touch. Read before the review sheet.
  Future<DeleteCheck> deleteCheck() async {
    final data = await _run('AccountDeleteCheck', const {});
    return DeleteCheck(
      ownedWorkspaces: (data['ownedWorkspaces'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(
            (item) => (
              id: item['id'] as String? ?? '',
              name: item['name'] as String? ?? '',
            ),
          )
          .toList(growable: false),
      storages: (data['storages'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      backupsAtStorage: (data['backupsAtStorage'] as num?)?.toInt() ?? 0,
      backupsOnOtherDevices:
          (data['backupsOnOtherDevices'] as num?)?.toInt() ?? 0,
    );
  }

  /// Deletes the account and its keys. With [deleteBackups], the personal
  /// backups at storage go first. Throws `BACKUPS_NOT_DELETED` (data `names`,
  /// `deletedIds`) when a backup stays; the account is then kept.
  Future<List<String>> deleteAccount({required bool deleteBackups}) async {
    final result = await _call('AccountDelete', {
      'deleteBackups': deleteBackups,
    });
    final deletedIds =
        (result['data'] is Map
            ? (result['data'] as Map)['deletedIds'] as List<dynamic>?
            : null) ??
        const <dynamic>[];
    if (result['success'] == true) {
      return deletedIds.whereType<String>().toList(growable: false);
    }
    if (result['code'] == 'BACKUPS_NOT_DELETED' ||
        result['code'] == 'CANCELLED') {
      final data = result['data'] is Map
          ? result['data'] as Map
          : const <dynamic, dynamic>{};
      throw BackupsNotDeletedException(
        names: (data['names'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toList(growable: false),
        deletedIds: deletedIds.whereType<String>().toList(growable: false),
        cancelled: result['code'] == 'CANCELLED',
      );
    }
    debugPrint('[EngineAccount] AccountDelete failed: ${result['code']}');
    final raw = (result['error'] as String?)?.trim();
    throw FfiException(
      raw == null || raw.isEmpty ? "Couldn't finish that. Try again." : raw,
      code: result['code'] as String?,
    );
  }

  /// Progress of a running account deletion, for the progress line.
  Future<({int total, int done})> deleteProgress() async {
    final data = await _run('AccountDeleteProgress', const {});
    return (
      total: (data['total'] as num?)?.toInt() ?? 0,
      done: (data['done'] as num?)?.toInt() ?? 0,
    );
  }

  /// Members of one workspace, for the hand-over picker.
  Future<List<AccountMember>> workspaceMembers(String workspaceId) async {
    final data = await _run('AccountWorkspaceMembers', {
      'workspaceId': workspaceId,
    });
    return (data['members'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AccountMember.fromJson)
        .toList(growable: false);
  }

  /// Gives a workspace to another member. The owner keeps no owner role.
  Future<void> workspaceHandOver({
    required String workspaceId,
    required String userId,
  }) async {
    await _run('AccountWorkspaceHandOver', {
      'workspaceId': workspaceId,
      'userId': userId,
    });
  }

  /// Workspaces this account belongs to, with its status on each.
  Future<List<AccountWorkspace>> workspaceList() async {
    final data = await _run('AccountWorkspaceList', const {});
    return (data['workspaces'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AccountWorkspace.fromJson)
        .toList(growable: false);
  }

  Future<AccountWorkspace> workspaceCreate(String name) async {
    final data = await _run('AccountWorkspaceCreate', {'name': name});
    return AccountWorkspace.fromJson(
      data['workspace'] as Map<String, dynamic>? ?? const {},
    );
  }

  Future<void> workspaceRename(String workspaceId, String name) async {
    await _run('AccountWorkspaceRename', {
      'workspaceId': workspaceId,
      'name': name,
    });
  }

  Future<void> workspaceLeave(String workspaceId) async {
    await _run('AccountWorkspaceLeave', {'workspaceId': workspaceId});
  }

  Future<void> workspaceDelete(String workspaceId) async {
    await _run('AccountWorkspaceDelete', {'workspaceId': workspaceId});
  }

  /// Roles a workspace offers, with their permission names. Used to decide
  /// which actions this account's role allows.
  Future<WorkspaceRoles> workspaceRoles(String workspaceId) async {
    final data = await _run('AccountWorkspaceRoles', {
      'workspaceId': workspaceId,
    });
    return WorkspaceRoles.fromJson(data);
  }

  /// Takes a member out. The team pass changes the team key next when that is
  /// needed. Open invite links are turned off, so the person cannot come back
  /// with one; the count says how many.
  Future<({bool keyChangeNeeded, int inviteLinksTurnedOff})>
  workspaceRemoveMember({
    required String workspaceId,
    required String userId,
  }) async {
    final data = await _run('AccountWorkspaceRemoveMember', {
      'workspaceId': workspaceId,
      'userId': userId,
    });
    return (
      keyChangeNeeded: data['keyChangeNeeded'] == true,
      inviteLinksTurnedOff:
          (data['inviteLinksTurnedOff'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> workspaceApproveMember({
    required String workspaceId,
    required String userId,
  }) async {
    await _run('AccountWorkspaceApproveMember', {
      'workspaceId': workspaceId,
      'userId': userId,
    });
  }

  Future<WorkspaceInviteResult> workspaceInviteEmail({
    required String workspaceId,
    required String email,
    required String role,
  }) async {
    final data = await _run('AccountWorkspaceInviteEmail', {
      'workspaceId': workspaceId,
      'email': email,
      'role': role,
    });
    return WorkspaceInviteResult.fromJson(data);
  }

  /// Makes an invite link. The token is returned once; the caller builds the
  /// link from the server address and must not store the token.
  Future<String> workspaceInviteLink({
    required String workspaceId,
    required String role,
  }) async {
    final data = await _run('AccountWorkspaceInviteLink', {
      'workspaceId': workspaceId,
      'role': role,
    });
    return data['token'] as String? ?? '';
  }

  Future<List<WorkspaceInvite>> workspaceInvites(String workspaceId) async {
    final data = await _run('AccountWorkspaceInvites', {
      'workspaceId': workspaceId,
    });
    return (data['invites'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(WorkspaceInvite.fromJson)
        .toList(growable: false);
  }

  Future<void> workspaceRevokeInvite({
    required String workspaceId,
    required String inviteId,
  }) async {
    await _run('AccountWorkspaceRevokeInvite', {
      'workspaceId': workspaceId,
      'inviteId': inviteId,
    });
  }

  /// Joins a workspace with an invite token. The status is `pending_approval`
  /// when the workspace requires admin approval, else `active`.
  Future<JoinedWorkspace> workspaceAccept(String token) async {
    final data = await _run('AccountWorkspaceAccept', {'token': token});
    final ws = data['workspace'] as Map<String, dynamic>? ?? const {};
    return (
      id: ws['id'] as String? ?? '',
      name: ws['name'] as String? ?? '',
      status: ws['status'] as String? ?? '',
    );
  }

  /// The policy object of a workspace. Needs `manage_policies`.
  Future<Map<String, dynamic>> workspacePolicies(String workspaceId) async {
    final data = await _run('AccountWorkspacePolicies', {
      'workspaceId': workspaceId,
    });
    return Map<String, dynamic>.from(
      data['policies'] as Map? ?? const <String, dynamic>{},
    );
  }

  /// Company sign-in of a workspace, or null when none is set. The secret is
  /// never returned.
  Future<WorkspaceSso?> workspaceSso(String workspaceId) async {
    final data = await _run('AccountWorkspaceSSOGet', {
      'workspaceId': workspaceId,
    });
    final sso = data['sso'];
    return sso is Map<String, dynamic> ? WorkspaceSso.fromJson(sso) : null;
  }

  /// Saves company sign-in. An empty or missing [clientSecret] keeps the
  /// stored secret; the secret is sent once and kept nowhere on this device.
  Future<WorkspaceSso> workspaceSsoSave({
    required String workspaceId,
    required String issuer,
    required String clientId,
    String? clientSecret,
    required bool requireSignIn,
  }) async {
    final data = await _run('AccountWorkspaceSSOSave', {
      'workspaceId': workspaceId,
      'issuer': issuer,
      'clientId': clientId,
      if (clientSecret != null && clientSecret.isNotEmpty)
        'clientSecret': clientSecret,
      'requireSignIn': requireSignIn,
    });
    return WorkspaceSso.fromJson(
      data['sso'] as Map<String, dynamic>? ?? const <String, dynamic>{},
    );
  }

  Future<void> workspaceSsoDelete(String workspaceId) async {
    await _run('AccountWorkspaceSSODelete', {'workspaceId': workspaceId});
  }

  Future<List<WorkspaceDomain>> workspaceDomains(String workspaceId) async {
    final data = await _run('AccountWorkspaceDomains', {
      'workspaceId': workspaceId,
    });
    return [
      for (final row in data['domains'] as List<dynamic>? ?? const [])
        if (row is Map<String, dynamic>) WorkspaceDomain.fromJson(row),
    ];
  }

  /// Claims a domain; the answer holds the DNS record to add.
  Future<WorkspaceDomain> workspaceDomainAdd({
    required String workspaceId,
    required String domain,
  }) async {
    final data = await _run('AccountWorkspaceDomainAdd', {
      'workspaceId': workspaceId,
      'domain': domain,
    });
    return WorkspaceDomain.fromJson(
      data['domain'] as Map<String, dynamic>? ?? const <String, dynamic>{},
    );
  }

  /// Checks the DNS record now. Throws `domain_not_verified` while it is
  /// missing.
  Future<WorkspaceDomain> workspaceDomainVerify({
    required String workspaceId,
    required String domain,
  }) async {
    final data = await _run('AccountWorkspaceDomainVerify', {
      'workspaceId': workspaceId,
      'domain': domain,
    });
    return WorkspaceDomain.fromJson(
      data['domain'] as Map<String, dynamic>? ?? const <String, dynamic>{},
    );
  }

  Future<void> workspaceDomainRemove({
    required String workspaceId,
    required String domain,
  }) async {
    await _run('AccountWorkspaceDomainRemove', {
      'workspaceId': workspaceId,
      'domain': domain,
    });
  }

  /// Saves the whole policy object; the server answers with what it kept.
  Future<Map<String, dynamic>> workspaceSavePolicies({
    required String workspaceId,
    required Map<String, dynamic> policies,
  }) async {
    final data = await _run('AccountWorkspaceSavePolicies', {
      'workspaceId': workspaceId,
      'policies': policies,
    });
    return Map<String, dynamic>.from(
      data['policies'] as Map? ?? const <String, dynamic>{},
    );
  }

  /// Makes a custom role, or renames and changes one when [roleId] is set.
  Future<WorkspaceRole> workspaceSaveRole({
    required String workspaceId,
    String? roleId,
    required String name,
    required List<String> permissions,
  }) async {
    final data = await _run('AccountWorkspaceSaveRole', {
      'workspaceId': workspaceId,
      if (roleId != null) 'roleId': roleId,
      'name': name,
      'permissions': permissions,
    });
    return WorkspaceRole.fromJson(
      data['role'] as Map<String, dynamic>? ?? const {},
    );
  }

  Future<void> workspaceDeleteRole({
    required String workspaceId,
    required String roleId,
  }) async {
    await _run('AccountWorkspaceDeleteRole', {
      'workspaceId': workspaceId,
      'roleId': roleId,
    });
  }

  /// Gives a member a preset or custom role (not owner; owner moves by
  /// hand-over only).
  Future<void> workspaceSetMemberRole({
    required String workspaceId,
    required String userId,
    required String role,
  }) async {
    await _run('AccountWorkspaceSetMemberRole', {
      'workspaceId': workspaceId,
      'userId': userId,
      'role': role,
    });
  }

  /// Active members who may approve a restore. Empty when the policy asks no
  /// approval, so a member reads whether approval applies without the policy.
  Future<List<RestoreApprover>> restoreApprovers(String workspaceId) async =>
      (await restoreApproval(workspaceId)).approvers;

  /// The approvers and whether the workspace requires approval. Required with
  /// no approver means nobody can approve a restore now.
  Future<({bool required, List<RestoreApprover> approvers})> restoreApproval(
    String workspaceId,
  ) async {
    final data = await _run('AccountRestoreApprovers', {
      'workspaceId': workspaceId,
    });
    final approvers = (data['approvers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(RestoreApprover.fromJson)
        .toList(growable: false);
    return (required: data['required'] == true, approvers: approvers);
  }

  Future<WorkspaceRestoreRequest> restoreRequestCreate({
    required String workspaceId,
    required RestoreRequestDetails details,
  }) async {
    final data = await _run('AccountRestoreRequest', {
      'workspaceId': workspaceId,
      'details': details.toJson(),
    });
    return WorkspaceRestoreRequest.fromJson(
      data['request'] as Map<String, dynamic>? ?? const {},
    );
  }

  /// Requests this account may answer, or see details of. Others get none.
  Future<List<WorkspaceRestoreRequest>> restoreRequests(
    String workspaceId,
  ) async {
    final data = await _run('AccountRestoreRequests', {
      'workspaceId': workspaceId,
    });
    return (data['requests'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(WorkspaceRestoreRequest.fromJson)
        .toList(growable: false);
  }

  Future<WorkspaceRestoreRequest> restoreStatus({
    required String workspaceId,
    required String requestId,
  }) async {
    final data = await _run('AccountRestoreStatus', {
      'workspaceId': workspaceId,
      'requestId': requestId,
    });
    return WorkspaceRestoreRequest.fromJson(
      data['request'] as Map<String, dynamic>? ?? const {},
    );
  }

  Future<WorkspaceRestoreRequest> restoreAnswer({
    required String workspaceId,
    required String requestId,
    required bool approve,
  }) async {
    final data = await _run('AccountRestoreAnswer', {
      'workspaceId': workspaceId,
      'requestId': requestId,
      'approve': approve,
    });
    return WorkspaceRestoreRequest.fromJson(
      data['request'] as Map<String, dynamic>? ?? const {},
    );
  }

  /// Spends the approved grant for one restore. Call once per restore.
  Future<WorkspaceRestoreRequest> restoreUse({
    required String workspaceId,
    required String requestId,
  }) async {
    final data = await _run('AccountRestoreUse', {
      'workspaceId': workspaceId,
      'requestId': requestId,
    });
    return WorkspaceRestoreRequest.fromJson(
      data['request'] as Map<String, dynamic>? ?? const {},
    );
  }

  /// One page of the audit log, newest first. [kind] filters on the server;
  /// text search runs on the device over the loaded entries.
  Future<AuditPage> auditList({
    required String workspaceId,
    int? before,
    String kind = '',
    int limit = 50,
  }) async {
    final data = await _run('AccountAuditList', {
      'workspaceId': workspaceId,
      if (before != null && before > 0) 'before': before,
      if (kind.isNotEmpty) 'kind': kind,
      'limit': limit,
    });
    return AuditPage(
      entries: (data['entries'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AuditEntry.fromJson)
          .toList(growable: false),
      nextBefore: (data['nextBefore'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Map<String, dynamic>> _run(
    String export,
    Map<String, dynamic> input,
  ) async {
    final result = await _call(export, input);
    if (result['success'] == true) {
      return (result['data'] as Map<String, dynamic>?) ?? const {};
    }
    final raw = (result['error'] as String?)?.trim();
    final code = result['code'] as String?;
    debugPrint('[EngineAccount] $export failed: $code');
    if ((code == 'session_ended' || code == 'device_wipe_required') &&
        !_sessionEnds.isClosed) {
      _sessionEnds.add(null);
    }
    throw FfiException(
      raw == null || raw.isEmpty ? "Couldn't finish that. Try again." : raw,
      code: code,
    );
  }
}

/// The non-secret state of the account on this device.
class EngineAccountStatus {
  const EngineAccountStatus({
    required this.vaultOpen,
    required this.signedIn,
    required this.email,
    required this.emailVerified,
    required this.bundleOpen,
    required this.setupPending,
    required this.mfaPending,
    required this.recoveryKeyUnconfirmed,
    this.waitingForDevices = false,
    this.waitingUntil = 0,
    this.hasPassword = false,
    this.sessionExpired = false,
    this.serverUrl = '',
    this.insecureTransport = false,
  });

  factory EngineAccountStatus.fromJson(Map<String, dynamic> json) {
    return EngineAccountStatus(
      vaultOpen: json['vaultOpen'] == true,
      signedIn: json['signedIn'] == true,
      email: json['email'] as String? ?? '',
      emailVerified: json['emailVerified'] == true,
      bundleOpen: json['bundleOpen'] == true,
      setupPending: json['setupPending'] == true,
      mfaPending: json['mfaPending'] == true,
      recoveryKeyUnconfirmed: json['recoveryKeyUnconfirmed'] == true,
      waitingForDevices: json['waitingForDevices'] == true,
      waitingUntil: (json['waitingUntil'] as num?)?.toInt() ?? 0,
      hasPassword: json['hasPassword'] == true,
      sessionExpired: json['sessionExpired'] == true,
      serverUrl: json['serverUrl'] as String? ?? '',
      insecureTransport: json['insecureTransport'] == true,
    );
  }

  final bool vaultOpen;
  final bool signedIn;
  final String email;
  final bool emailVerified;
  final bool bundleOpen;
  final bool setupPending;
  final bool mfaPending;
  final bool recoveryKeyUnconfirmed;

  /// This device waits for another device to send its keys.
  final bool waitingForDevices;

  /// Unix seconds when the wait ends; 0 when unknown.
  final int waitingUntil;

  /// False for a signed-out device and for an account made by a company or
  /// social sign-in, which has no password to change.
  final bool hasPassword;

  /// The session is over but the keys are still here: backups go on, and a new
  /// sign-in to the same account carries on from them.
  final bool sessionExpired;

  /// The server this account is signed in to. Empty when signed out.
  final String serverUrl;

  /// The server's address is plain http.
  final bool insecureTransport;
}

/// What one account pass did for the app: the workspaces this device left the
/// pass with, and the backups that were in them.
class AccountPassResult {
  const AccountPassResult({
    this.removedWorkspaceIds = const [],
    this.removedBackupIds = const [],
  });

  factory AccountPassResult.fromJson(Map<String, dynamic> json) {
    List<String> ids(String key) => (json[key] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
    return AccountPassResult(
      removedWorkspaceIds: ids('removedWorkspaceIds'),
      removedBackupIds: ids('removedBackupIds'),
    );
  }

  final List<String> removedWorkspaceIds;
  final List<String> removedBackupIds;
}

/// A workspace member, for the hand-over picker. [role] is the role's name.
class AccountMember {
  const AccountMember({
    required this.userId,
    required this.email,
    required this.role,
    required this.status,
    this.roleKey = '',
  });

  factory AccountMember.fromJson(Map<String, dynamic> json) {
    return AccountMember(
      userId: json['userId'] as String? ?? '',
      email: json['email'] as String? ?? '',
      role: json['roleName'] as String? ?? '',
      status: json['status'] as String? ?? '',
      roleKey: json['role'] as String? ?? '',
    );
  }

  final String userId;
  final String email;
  final String role;

  /// Workspace membership state, for example `active` or `pending`.
  final String status;

  /// The role's key (a preset key or a custom role id), for permission checks.
  final String roleKey;
}

/// A workspace this account belongs to. [waitingForTeam] is true while this
/// device has no team key copy at the current generation.
class AccountWorkspace {
  const AccountWorkspace({
    required this.id,
    required this.name,
    required this.role,
    required this.roleName,
    required this.status,
    required this.keyGeneration,
    required this.keyChangeNeeded,
    required this.waitingForTeam,
    this.twoFactorRequired = false,
  });

  factory AccountWorkspace.fromJson(Map<String, dynamic> json) {
    return AccountWorkspace(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      role: json['role'] as String? ?? '',
      roleName: json['roleName'] as String? ?? '',
      status: json['status'] as String? ?? '',
      keyGeneration: (json['keyGeneration'] as num?)?.toInt() ?? 0,
      keyChangeNeeded: json['keyChangeNeeded'] == true,
      waitingForTeam: json['waitingForTeam'] == true,
      twoFactorRequired: json['twoFactorRequired'] == true,
    );
  }

  final String id;
  final String name;

  /// The role's key, for example `owner`, `admin`, `member` or `restore_only`.
  final String role;
  final String roleName;

  /// `active` or `pending_approval`.
  final String status;
  final int keyGeneration;
  final bool keyChangeNeeded;
  final bool waitingForTeam;

  /// The workspace asks for two-step verification and this account has none, so
  /// its backups stay closed.
  final bool twoFactorRequired;

  bool get pendingApproval => status == 'pending_approval';
}

/// The workspace an invite token joined, with its status.
typedef JoinedWorkspace = ({String id, String name, String status});

/// A pending email or link invite. [email] is empty for a link.
class WorkspaceInvite {
  const WorkspaceInvite({
    required this.id,
    required this.kind,
    required this.email,
    required this.role,
    required this.roleName,
    required this.expiresAt,
    required this.expired,
  });

  factory WorkspaceInvite.fromJson(Map<String, dynamic> json) {
    return WorkspaceInvite(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      email: json['email'] as String? ?? '',
      role: json['role'] as String? ?? '',
      roleName: json['roleName'] as String? ?? '',
      expiresAt:
          DateTime.tryParse(json['expiresAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      expired: json['expired'] == true,
    );
  }

  final String id;
  final String kind;
  final String email;
  final String role;
  final String roleName;
  final DateTime expiresAt;
  final bool expired;
}

class WorkspaceInviteResult {
  const WorkspaceInviteResult({
    required this.invite,
    required this.emailSent,
    required this.memberStatus,
  });

  factory WorkspaceInviteResult.fromJson(Map<String, dynamic> json) {
    return WorkspaceInviteResult(
      invite: WorkspaceInvite.fromJson(
        json['invite'] as Map<String, dynamic>? ?? const {},
      ),
      emailSent: json['emailSent'] == true,
      memberStatus: json['memberStatus'] as String? ?? '',
    );
  }

  final WorkspaceInvite invite;
  final bool emailSent;

  /// `invited` when the address already has an account, else empty.
  final String memberStatus;
}

/// A role with the permission names it grants.
class WorkspaceRole {
  const WorkspaceRole({
    required this.id,
    required this.name,
    required this.permissions,
  });

  factory WorkspaceRole.fromJson(Map<String, dynamic> json) {
    return WorkspaceRole(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      permissions: (json['permissions'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
    );
  }

  final String id;
  final String name;
  final List<String> permissions;
}

class WorkspaceRoles {
  const WorkspaceRoles({required this.presets, required this.custom});

  factory WorkspaceRoles.fromJson(Map<String, dynamic> json) {
    List<WorkspaceRole> read(String key) =>
        (json[key] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(WorkspaceRole.fromJson)
            .toList(growable: false);
    return WorkspaceRoles(presets: read('presets'), custom: read('custom'));
  }

  final List<WorkspaceRole> presets;
  final List<WorkspaceRole> custom;

  /// Permissions the role with [roleKey] grants; none when the key is unknown.
  Set<String> permissionsOf(String roleKey) {
    for (final role in [...presets, ...custom]) {
      if (role.id == roleKey) return role.permissions.toSet();
    }
    return const {};
  }
}

/// A workspace the account owns and cannot leave without a new owner.
typedef OwnedWorkspace = ({String id, String name});

class DeleteCheck {
  const DeleteCheck({
    required this.ownedWorkspaces,
    required this.storages,
    required this.backupsAtStorage,
    required this.backupsOnOtherDevices,
  });

  final List<OwnedWorkspace> ownedWorkspaces;

  /// Storage names that hold personal backups, `This device` included.
  final List<String> storages;
  final int backupsAtStorage;

  /// Backups on another device's own disk. They stay and are counted.
  final int backupsOnOtherDevices;
}

/// Account deletion stopped: [names] are the backups still at storage and
/// [deletedIds] the ones already removed. The account is kept.
class BackupsNotDeletedException implements Exception {
  const BackupsNotDeletedException({
    required this.names,
    required this.deletedIds,
    this.cancelled = false,
  });

  final List<String> names;
  final List<String> deletedIds;

  /// True when the person stopped the deletion (`CANCELLED`), not when a
  /// backup failed.
  final bool cancelled;
}

class AccountDevice {
  const AccountDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.city,
    required this.lastSeenAt,
    required this.current,
  });

  factory AccountDevice.fromJson(Map<String, dynamic> json) {
    return AccountDevice(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      city: json['city'] as String? ?? '',
      lastSeenAt: DateTime.tryParse(json['lastSeenAt'] as String? ?? ''),
      current: json['current'] == true,
    );
  }

  final String id;
  final String name;
  final String platform;

  /// Empty when unknown.
  final String city;
  final DateTime? lastSeenAt;

  /// True for the device the app runs on.
  final bool current;
}

class SignOutCheck {
  const SignOutCheck({
    required this.backupsStopping,
    required this.keysNotMoved,
  });

  /// Backups on this device whose keys stop here when it signs out.
  final int backupsStopping;

  /// Keys, logins and settings on this device that the account does not hold
  /// yet. The engine moves them first, and refuses the sign-out when it can't.
  final int keysNotMoved;
}

class AccountAlert {
  const AccountAlert({
    required this.id,
    required this.kind,
    required this.deviceName,
    required this.city,
    required this.refId,
    required this.createdAt,
    required this.read,
  });

  factory AccountAlert.fromJson(Map<String, dynamic> json) {
    return AccountAlert(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? '',
      deviceName: json['deviceName'] as String? ?? '',
      city: json['city'] as String? ?? '',
      refId: json['refId'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
      read: json['read'] == true,
    );
  }

  final String id;

  /// Engine kind, for example `keys_handed_over`.
  final String kind;
  final String deviceName;
  final String city;

  /// Points at the record behind the alert (a key handover for
  /// `keys_handed_over`).
  final String refId;
  final DateTime? createdAt;
  final bool read;
}

class AccountApprovalRequest {
  const AccountApprovalRequest({
    required this.id,
    required this.deviceName,
    required this.platform,
    required this.city,
    required this.numbers,
    this.kind = 'device',
  });

  factory AccountApprovalRequest.fromJson(Map<String, dynamic> json) {
    return AccountApprovalRequest(
      id: json['id'] as String? ?? '',
      deviceName: json['deviceName'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      city: json['city'] as String? ?? '',
      numbers: (json['numbers'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(growable: false),
      kind: json['kind'] as String? ?? 'device',
    );
  }

  final String id;
  final String deviceName;
  final String platform;
  final String city;

  /// Three numbers in random order; one is the number on the new device.
  final List<String> numbers;

  /// `device` (a new device joins) or `sign_in` (a sign-in tap).
  final String kind;
}

/// The result of a sign-in step: either the session is open (with or without
/// the account keys on this device), or a second factor is needed.
class AccountSignInStep {
  const AccountSignInStep({
    required this.mfaRequired,
    required this.methods,
    required this.bundleOpen,
    required this.backupsMoved,
    this.recoveryKey,
  });

  factory AccountSignInStep.fromJson(Map<String, dynamic> json) {
    final methods = (json['methods'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
    return AccountSignInStep(
      mfaRequired: json['status'] == 'mfa_required',
      methods: methods,
      bundleOpen: json['bundleOpen'] == true,
      backupsMoved: (json['backupsMoved'] as num?)?.toInt() ?? 0,
      recoveryKey: json['recoveryKey'] as String?,
    );
  }

  final bool mfaRequired;

  /// The recovery key of a new account, present once. Null otherwise.
  final String? recoveryKey;
  final List<String> methods;
  final bool bundleOpen;

  /// Backups that moved from this device's vault into the account. Zero when
  /// none moved.
  final int backupsMoved;
}

/// Which two-step methods this account has on. Non-secret.
class EngineTwoStepStatus {
  const EngineTwoStepStatus({
    required this.enabled,
    required this.totpEnabled,
    required this.emailEnabled,
    required this.deviceEnabled,
    required this.recoveryCodesRemaining,
  });

  factory EngineTwoStepStatus.fromJson(Map<String, dynamic> json) {
    return EngineTwoStepStatus(
      enabled: json['enabled'] == true,
      totpEnabled: json['totpEnabled'] == true,
      emailEnabled: json['emailEnabled'] == true,
      deviceEnabled: json['deviceEnabled'] == true,
      recoveryCodesRemaining:
          (json['recoveryCodesRemaining'] as num?)?.toInt() ?? 0,
    );
  }

  final bool enabled;
  final bool totpEnabled;
  final bool emailEnabled;
  final bool deviceEnabled;
  final int recoveryCodesRemaining;
}

/// A passkey or security key on the account. Non-secret. [prfCopy] says it can
/// open the account keys; without it the key is a second step only.
class AccountPasskey {
  const AccountPasskey({
    required this.id,
    required this.kind,
    required this.name,
    required this.provider,
    required this.prfCopy,
    required this.createdAt,
  });

  factory AccountPasskey.fromJson(Map<String, dynamic> json) {
    return AccountPasskey(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? 'passkey',
      name: json['name'] as String? ?? '',
      provider: json['provider'] as String? ?? '',
      prfCopy: json['prfCopy'] == true,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? ''),
    );
  }

  final String id;

  /// `passkey` or `security_key`.
  final String kind;
  final String name;

  /// The authenticator's name, from the community AAGUID list. Empty when
  /// the list has none.
  final String provider;
  final bool prfCopy;
  final DateTime? createdAt;

  bool get isSecurityKey => kind == 'security_key';
}

/// A passkey made now, and whether the platform gave the PRF output that
/// lets it open the account keys.
class AccountPasskeyRegistered {
  const AccountPasskeyRegistered({
    required this.passkey,
    required this.prfSupported,
  });

  final AccountPasskey passkey;
  final bool prfSupported;
}

/// The one-time key for an authenticator app.
class TwoStepAppSetup {
  const TwoStepAppSetup({required this.secret, required this.otpauthUrl});

  final String secret;
  final String otpauthUrl;
}

class AccountApproval {
  const AccountApproval({
    required this.id,
    required this.number,
    required this.expiresAt,
  });

  final String id;
  final String number;

  /// Unix seconds.
  final int expiresAt;
}

class AccountApprovalStatus {
  const AccountApprovalStatus({required this.status, required this.bundleOpen});

  /// `pending`, `approved`, `denied` or `expired`.
  final String status;
  final bool bundleOpen;
}

/// The engine account wrapper. The server address comes from the app's saved
/// settings.
///
/// Kept for the app's life: an ended session is reported once, on the wrapper
/// that made the call, so every caller must share one.
@Riverpod(keepAlive: true)
EngineAccount engineAccount(Ref ref) {
  final account = EngineAccount(
    serverUrl: () => ref.read(syncServerUrlProvider.future),
    platform: accountPlatformName(),
    webDeviceIds: kIsWeb
        ? DatabaseWebDeviceIdStore(ref.read(appDatabaseProvider))
        : null,
  );
  ref.onDispose(account.dispose);
  return account;
}

/// Maps the running platform to the engine's platform name.
String accountPlatformName() {
  if (kIsWeb) return 'web';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  if (Platform.isLinux) return 'linux';
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  return 'linux';
}

/// The name this device shows on the Devices page.
String accountDeviceName(String platform) {
  return switch (platform) {
    'macos' => 'Mac',
    'windows' => 'Windows PC',
    'linux' => 'Linux computer',
    'android' => 'Android phone',
    'ios' => 'iPhone',
    _ => 'Web browser',
  };
}
