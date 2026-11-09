import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../core/vault/vault_models.dart';

/// Syncs the encrypted vault record (never plaintext) to the account server so
/// a new device can fetch it during Cloud Recovery.
class VaultSyncService {
  VaultSyncService({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final http.Client _client;

  Future<void> upload(VaultRecord record) async {
    final token = await tokenProvider();
    if (token == null) {
      throw const VaultSyncException(
        'Sign in to use Cloud Recovery.',
        code: 'not_signed_in',
      );
    }
    final response = await _client.put(
      Uri.parse('$baseUrl/api/v1/vault'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'vault': record.toJson(),
        'generation': record.generation,
      }),
    );
    if (response.statusCode != 200) {
      throw VaultSyncException(
        _message(response, 'Could not sync the encrypted vault.'),
        code: 'vault_sync_failed',
      );
    }
  }

  Future<VaultRecord?> download() async {
    final token = await tokenProvider();
    if (token == null) {
      throw const VaultSyncException(
        'Sign in to recover your vault.',
        code: 'not_signed_in',
      );
    }
    final response = await _client.get(
      Uri.parse('$baseUrl/api/v1/vault'),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw VaultSyncException(
        _message(response, 'Could not load the encrypted vault.'),
        code: 'vault_sync_failed',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final vault = body['vault'];
    if (vault is! Map<String, dynamic>) return null;
    return VaultRecord.fromJson(vault);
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

class VaultSyncException implements Exception {
  const VaultSyncException(this.message, {required this.code});

  final String message;
  final String code;

  @override
  String toString() => message;
}
