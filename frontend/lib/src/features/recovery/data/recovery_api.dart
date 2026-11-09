import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../core/vault/vault_models.dart';
import 'vault_sync_service.dart';
import 'recovery_crypto.dart';

class RecoveryStatus {
  const RecoveryStatus({
    required this.enrolled,
    required this.delayHours,
    this.activeRequestId,
    this.activeRequestStatus,
    this.executeAfter,
  });

  factory RecoveryStatus.fromJson(Map<String, dynamic> json) {
    final active = json['activeRequest'] as Map<String, dynamic>?;
    return RecoveryStatus(
      enrolled: json['enrolled'] as bool? ?? false,
      delayHours: json['delayHours'] as int? ?? 24,
      activeRequestId: active?['requestId'] as String?,
      activeRequestStatus: active?['status'] as String?,
      executeAfter: DateTime.tryParse(active?['executeAfter'] as String? ?? ''),
    );
  }

  final bool enrolled;
  final int delayHours;
  final String? activeRequestId;
  final String? activeRequestStatus;
  final DateTime? executeAfter;
}

class RecoveryIssued {
  const RecoveryIssued({
    required this.message,
    this.requestId,
    this.requestToken,
  });

  final String message;
  final String? requestId;
  final String? requestToken;
}

class RecoveryVerifyResult {
  const RecoveryVerifyResult({
    required this.status,
    required this.executeAfter,
  });

  final String status;
  final DateTime executeAfter;
}

class RecoveryRequestStatus {
  const RecoveryRequestStatus({
    required this.status,
    required this.canComplete,
    this.executeAfter,
  });

  final String status;
  final bool canComplete;
  final DateTime? executeAfter;
}

class RecoveredVault {
  const RecoveredVault({required this.record, required this.vaultKey});

  final VaultRecord record;
  final List<int> vaultKey;
}

/// Client for the opt-in Cloud Recovery API. Only ciphertext and request
/// tokens cross the wire; the vault key is sealed to the deployment KMS.
class RecoveryApi {
  RecoveryApi({
    required this.baseUrl,
    required this.tokenProvider,
    RecoveryCrypto? crypto,
    VaultSyncService? vaultSync,
    http.Client? client,
  }) : _crypto = crypto ?? RecoveryCrypto(),
       _vaultSync =
           vaultSync ??
           VaultSyncService(
             baseUrl: baseUrl,
             tokenProvider: tokenProvider,
             client: client,
           ),
       _client = client ?? http.Client();

  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final RecoveryCrypto _crypto;
  final VaultSyncService _vaultSync;
  final http.Client _client;

  Future<void> enroll({
    required List<int> vaultKey,
    required int delayHours,
    VaultRecord? record,
  }) async {
    final token = await tokenProvider();
    if (token == null) {
      throw const RecoveryException(
        'Sign in before enabling Cloud Recovery.',
        code: 'not_signed_in',
      );
    }
    if (record != null) {
      await _vaultSync.upload(record);
    }
    final publicKey = await _kmsPublicKey();
    final ephemeral = await _crypto.newEphemeralKeyPair();
    final envelope = await _crypto.sealToKms(
      plaintext: vaultKey,
      kmsPublicKeyBase64: publicKey,
      ephemeralKeyPair: ephemeral,
    );
    final response = await _client.post(
      Uri.parse('$baseUrl/api/v1/recovery/enroll'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'escrowBlob': jsonEncode(envelope),
        'delayHours': delayHours,
        'consentVersion': '2026-10-27',
      }),
    );
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Could not enable Cloud Recovery.'),
        code: 'enroll_failed',
      );
    }
  }

  Future<RecoveryStatus> status() async {
    final token = await tokenProvider();
    if (token == null) {
      throw const RecoveryException(
        'Sign in to view Cloud Recovery.',
        code: 'not_signed_in',
      );
    }
    final response = await _client.get(
      Uri.parse('$baseUrl/api/v1/recovery/status'),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Could not load Cloud Recovery status.'),
        code: 'status_failed',
      );
    }
    return RecoveryStatus.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  Future<void> disable() async {
    final token = await tokenProvider();
    if (token == null) {
      throw const RecoveryException(
        'Sign in to change Cloud Recovery.',
        code: 'not_signed_in',
      );
    }
    final response = await _client.delete(
      Uri.parse('$baseUrl/api/v1/recovery/enrollment'),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Could not turn off Cloud Recovery.'),
        code: 'disable_failed',
      );
    }
  }

  Future<RecoveryIssued> request(String email) async {
    final response = await _client.post(
      Uri.parse('$baseUrl/api/v1/recovery/request'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email}),
    );
    if (response.statusCode != 202) {
      throw RecoveryException(
        _message(response, 'Could not start recovery.'),
        code: 'request_failed',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return RecoveryIssued(
      message: body['message']?.toString() ?? 'Check your email.',
      requestId: body['requestId'] as String?,
      requestToken: body['requestToken'] as String?,
    );
  }

  Future<RecoveryVerifyResult> verifyOtp({
    required String requestId,
    required String requestToken,
    required String otp,
    required String deviceId,
  }) async {
    final response = await _client.post(
      Uri.parse('$baseUrl/api/v1/recovery/verify-otp'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'requestId': requestId,
        'requestToken': requestToken,
        'otp': otp,
        'deviceId': deviceId,
      }),
    );
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'That code is not valid.'),
        code: 'otp_failed',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return RecoveryVerifyResult(
      status: body['status']?.toString() ?? 'waiting',
      executeAfter:
          DateTime.tryParse(body['executeAfter']?.toString() ?? '') ??
          DateTime.now().add(const Duration(hours: 24)),
    );
  }

  Future<RecoveryRequestStatus> requestStatus({
    required String requestId,
    required String requestToken,
  }) async {
    final uri = Uri.parse('$baseUrl/api/v1/recovery/request/$requestId/status')
        .replace(queryParameters: {'token': requestToken});
    final response = await _client.get(uri);
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Could not check recovery status.'),
        code: 'status_failed',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return RecoveryRequestStatus(
      status: body['status']?.toString() ?? 'unknown',
      canComplete: body['canComplete'] as bool? ?? false,
      executeAfter: DateTime.tryParse(body['executeAfter']?.toString() ?? ''),
    );
  }

  Future<void> cancel({
    required String requestId,
    required String requestToken,
  }) async {
    final response = await _client.post(
      Uri.parse('$baseUrl/api/v1/recovery/cancel'),
      headers: {
        'Content-Type': 'application/json',
        'X-Recovery-Token': requestToken,
      },
      body: jsonEncode({'requestId': requestId, 'requestToken': requestToken}),
    );
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Could not cancel recovery.'),
        code: 'cancel_failed',
      );
    }
  }

  Future<RecoveredVault> complete({
    required String requestId,
    required String requestToken,
  }) async {
    final ephemeral = await _crypto.newEphemeralKeyPair();
    final publicKey = await _crypto.publicKeyBase64(ephemeral);
    final response = await _client.post(
      Uri.parse('$baseUrl/api/v1/recovery/complete'),
      headers: {
        'Content-Type': 'application/json',
        'X-Recovery-Token': requestToken,
      },
      body: jsonEncode({
        'requestId': requestId,
        'requestToken': requestToken,
        'clientEphemeralPublicKey': publicKey,
      }),
    );
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Recovery is not ready yet.'),
        code: 'complete_failed',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final rawEnvelope = body['escrowEnvelope'];
    if (rawEnvelope is! String) {
      throw const RecoveryException(
        'Recovery returned no key.',
        code: 'complete_empty',
      );
    }
    final envelope = jsonDecode(rawEnvelope) as Map<String, dynamic>;
    final vaultKey = await _crypto.openFromKms(
      envelope: envelope,
      ephemeralKeyPair: ephemeral,
    );
    final record = await _vaultSync.download();
    if (record == null) {
      throw const RecoveryException(
        'The encrypted vault is not available on the server.',
        code: 'vault_missing',
      );
    }
    return RecoveredVault(record: record, vaultKey: vaultKey);
  }

  Future<String> _kmsPublicKey() async {
    final response = await _client.get(
      Uri.parse('$baseUrl/api/v1/recovery/kms/public-key'),
    );
    if (response.statusCode != 200) {
      throw RecoveryException(
        _message(response, 'Cloud Recovery is unavailable.'),
        code: 'kms_unavailable',
      );
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['publicKey']
        as String;
  }

  String _message(http.Response response, String fallback) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return (body['error'] ?? body['message'] ?? fallback).toString();
    } catch (_) {
      return fallback;
    }
  }
}

class RecoveryException implements Exception {
  const RecoveryException(this.message, {required this.code});

  final String message;
  final String code;

  @override
  String toString() => message;
}
