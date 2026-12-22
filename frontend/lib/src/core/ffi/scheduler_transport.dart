import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'scheduler.dart';
import 'scheduler_ffi.dart';
import 'scheduler_platform.dart';

part 'scheduler_transport.g.dart';

/// Typed wrapper over the scheduler FFI exports and their JSON envelope.
class SchedulerTransport {
  SchedulerTransport(this._ffi);

  final SchedulerFfi _ffi;

  Map<String, dynamic> _invoke(String export, Object? input) {
    final String? encoded;
    if (input == null) {
      encoded = null;
    } else if (input is String) {
      encoded = input;
    } else {
      encoded = jsonEncode(input);
    }

    final String raw;
    try {
      raw = _ffi.invoke(export, encoded);
    } catch (_) {
      throw const SchedulerException(
        'The scheduler could not be called.',
        code: SchedulerErrorCodes.ffiError,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const SchedulerException(
        'The scheduler returned invalid data.',
        code: SchedulerErrorCodes.invalidResponse,
      );
    }
    if (decoded is! Map) {
      throw const SchedulerException(
        'The scheduler returned invalid data.',
        code: SchedulerErrorCodes.invalidResponse,
      );
    }
    final envelope = Map<String, dynamic>.from(decoded);
    final exitCode = envelope['exit_code'] is num
        ? (envelope['exit_code'] as num).toInt()
        : null;

    if (envelope['success'] != true) {
      final rawData = envelope['data'];
      final data = rawData is Map ? Map<String, dynamic>.from(rawData) : null;
      SchedulerSlotOwner? owner;
      final rawOwner = data?['owner'];
      if (rawOwner is Map) {
        owner = SchedulerSlotOwner.fromJson(
          Map<String, dynamic>.from(rawOwner),
        );
      }
      throw SchedulerException(
        envelope['error']?.toString() ?? 'The scheduler call failed.',
        code: envelope['code']?.toString() ?? SchedulerErrorCodes.internal,
        exitCode: exitCode,
        owner: owner,
        data: data,
      );
    }

    final rawData = envelope['data'];
    if (rawData == null) return const {};
    if (rawData is Map) return Map<String, dynamic>.from(rawData);
    throw const SchedulerException(
      'The scheduler returned invalid data.',
      code: SchedulerErrorCodes.invalidResponse,
    );
  }

  SchedulerStartResult start(SchedulerPaths paths, {String mode = 'desktop'}) {
    final json = paths.toJson();
    if (mode.isNotEmpty) json['mode'] = mode;
    return SchedulerStartResult.fromJson(
      _invoke('SyncterSchedulerStart', json),
    );
  }

  SchedulerStopResult stop({required String reason}) {
    return SchedulerStopResult.fromJson(
      _invoke('SyncterSchedulerStop', {'reason': reason}),
    );
  }

  SchedulerWakeResult wake() {
    return SchedulerWakeResult.fromJson(
      _invoke('SyncterSchedulerWake', const <String, dynamic>{}),
    );
  }

  SchedulerRunOnceResult runOnce({
    required String trigger,
    SchedulerConditionValues? conditions,
    int deadlineMs = 0,
    SchedulerPaths? paths,
  }) {
    final json = <String, dynamic>{
      'trigger': trigger,
      if (conditions != null) 'conditions': conditions.toJson(),
      if (deadlineMs > 0) 'deadline_ms': deadlineMs,
      if (paths != null) ...paths.toJson(),
    };
    return SchedulerRunOnceResult.fromJson(
      _invoke('SyncterSchedulerRunOnce', json),
    );
  }

  SchedulerState state() {
    return SchedulerState.fromJson(_invoke('SyncterSchedulerState', null));
  }

  SchedulerPauseResult pause({String jobId = '', bool all = false}) {
    final input = all ? <String, dynamic>{'all': true} : {'jobId': jobId};
    return SchedulerPauseResult.fromJson(
      _invoke('SyncterSchedulerPause', input),
    );
  }

  SchedulerResumeResult resume(String jobId) {
    return SchedulerResumeResult.fromJson(
      _invoke('SyncterSchedulerResume', {'jobId': jobId}),
    );
  }

  SchedulerCancelResult cancel(String jobId) {
    return SchedulerCancelResult.fromJson(
      _invoke('SyncterSchedulerCancel', {'jobId': jobId}),
    );
  }

  /// The × on a waiting cleanup row: skips only that cleanup by one interval.
  void cancelWaitingCleanup(String repositoryId) {
    _invoke('SyncterSchedulerCancelWaitingCleanup', {
      'repositoryId': repositoryId,
    });
  }

  SchedulerSetVaultResult setVault({
    required String vaultPath,
    required List<int> vaultKey,
  }) {
    if (vaultPath.isEmpty) {
      throw const SchedulerException(
        'Vault path is required.',
        code: SchedulerErrorCodes.invalidInput,
      );
    }
    if (vaultKey.length != 32) {
      throw const SchedulerException(
        'The vault key must be 32 bytes.',
        code: SchedulerErrorCodes.invalidInput,
      );
    }
    return SchedulerSetVaultResult.fromJson(
      _invoke('SyncterSchedulerSetVault', {
        'vault_path': vaultPath,
        'vault_key_b64': base64Encode(vaultKey),
      }),
    );
  }

  SchedulerClearVaultResult clearVault() {
    return SchedulerClearVaultResult.fromJson(
      _invoke('SyncterSchedulerClearVault', const <String, dynamic>{}),
    );
  }

  SchedulerAcquireSlotResult acquireBackupSlot({
    required String jobId,
    int waitMs = 0,
  }) {
    return SchedulerAcquireSlotResult.fromJson(
      _invoke('SyncterSchedulerAcquireBackupSlot', {
        'jobId': jobId,
        'wait_ms': waitMs,
      }),
    );
  }

  SchedulerReleaseSlotResult releaseBackupSlot(String jobId) {
    return SchedulerReleaseSlotResult.fromJson(
      _invoke('SyncterSchedulerReleaseBackupSlot', {'jobId': jobId}),
    );
  }

  SchedulerSetConditionsResult setConditions(
    SchedulerConditionValues conditions,
  ) {
    return SchedulerSetConditionsResult.fromJson(
      _invoke('SyncterSchedulerSetConditions', conditions.toJson()),
    );
  }

  SchedulerCancelBackupJobResult cancelBackupJob(String jobId) {
    return SchedulerCancelBackupJobResult.fromJson(
      _invoke('SyncterCancelBackupJob', {'jobId': jobId}),
    );
  }
}

@Riverpod(keepAlive: true)
SchedulerTransport schedulerTransport(Ref ref) {
  return SchedulerTransport(createSchedulerFfi());
}
