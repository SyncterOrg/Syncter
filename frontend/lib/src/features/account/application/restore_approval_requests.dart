import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart' show FfiException;
import '../data/engine_account.dart';
import '../data/workspace_admin_models.dart';

part 'restore_approval_requests.g.dart';

/// The restore requests this device sent, by what they ask for. An approval
/// that comes after the person left the screen, or restarted the app, is found
/// here the next time they start the same restore.
class RestoreApprovalRequests {
  RestoreApprovalRequests(this._database, this._account);

  static const _key = 'restore_approval_requests';

  /// Older requests are forgotten first.
  static const _limit = 50;

  final AppDatabase _database;
  final EngineAccount _account;

  /// The request already sent for the same work: waiting, declined, or
  /// approved and still open. Null when a new one is needed.
  Future<WorkspaceRestoreRequest?> find(
    String workspaceId,
    RestoreRequestDetails details,
  ) async {
    final id = (await _read())[await _signature(workspaceId, details)];
    if (id == null) return null;
    try {
      final request = await _account.restoreStatus(
        workspaceId: workspaceId,
        requestId: id,
      );
      if (request.pending || request.denied || request.grantOpen) {
        return request;
      }
    } on FfiException catch (error) {
      // Another account, or a server that no longer has it: ask again. Any
      // other failure leaves the request for the next try.
      if (error.code != 'request_not_found') rethrow;
    }
    await forget(workspaceId, details);
    return null;
  }

  Future<void> remember(
    String workspaceId,
    RestoreRequestDetails details,
    String requestId,
  ) async {
    final signature = await _signature(workspaceId, details);
    await _change((saved) {
      saved
        ..remove(signature)
        ..[signature] = requestId;
      while (saved.length > _limit) {
        saved.remove(saved.keys.first);
      }
    });
  }

  /// Drops the request once it is used up, declined or expired.
  Future<void> forget(String workspaceId, RestoreRequestDetails details) async {
    final signature = await _signature(workspaceId, details);
    await _change((saved) => saved.remove(signature));
  }

  /// An approval counts only for the same workspace, backup, version, scope
  /// and items. Hashed, so no file name is kept here.
  Future<String> _signature(
    String workspaceId,
    RestoreRequestDetails details,
  ) async {
    final text = jsonEncode([
      workspaceId,
      details.backupId,
      details.scope,
      details.versionAt?.toUtc().toIso8601String(),
      [...details.paths]..sort(),
    ]);
    final hash = await Sha256().hash(utf8.encode(text));
    return base64Url.encode(hash.bytes);
  }

  Future<Map<String, String>> _read() async {
    try {
      final row = await (_database.select(
        _database.appPreferences,
      )..where((table) => table.key.equals(_key))).getSingleOrNull();
      if (row == null) return {};
      return Map<String, String>.from(jsonDecode(row.value) as Map);
    } on Object catch (error) {
      debugPrint('[RestoreApprovals] read failed: ${error.runtimeType}');
      return {};
    }
  }

  /// A failed write costs only the memory of a request, so it never stops the
  /// restore.
  Future<void> _change(void Function(Map<String, String> saved) change) async {
    try {
      await _database.transaction(() async {
        final saved = await _read();
        change(saved);
        await _database
            .into(_database.appPreferences)
            .insertOnConflictUpdate(
              AppPreferencesCompanion.insert(
                key: _key,
                value: jsonEncode(saved),
              ),
            );
      });
    } on Object catch (error) {
      debugPrint('[RestoreApprovals] save failed: ${error.runtimeType}');
    }
  }
}

@Riverpod(keepAlive: true)
RestoreApprovalRequests restoreApprovalRequests(Ref ref) =>
    RestoreApprovalRequests(
      ref.watch(appDatabaseProvider),
      ref.watch(engineAccountProvider),
    );
