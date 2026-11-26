import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../auth/data/sync_client_service.dart';

part 'sharing_service.g.dart';

class SharingException implements Exception {
  const SharingException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SharingService {
  SharingService(this.sync, {FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage(),
      _aead = AesGcm.with256bits();

  static const _privateKey = 'syncter_share_identity_private';
  static const _publicKey = 'syncter_share_identity_public';

  final SyncClientService sync;
  final FlutterSecureStorage _storage;
  final AesGcm _aead;

  Future<String> ensureIdentity() async {
    final existing = await _storage.read(key: _publicKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final pair = await X25519().newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    final public = await pair.extractPublicKey();
    await _storage.write(key: _privateKey, value: base64Encode(privateBytes));
    await _storage.write(key: _publicKey, value: base64Encode(public.bytes));
    return base64Encode(public.bytes);
  }

  Future<void> publishIdentity() async {
    final publicKey = await ensureIdentity();
    final response = await _request(
      'PUT',
      '/api/v1/shares/key',
      body: jsonEncode({'public_key': publicKey}),
    );
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not publish key. Check your connection and try again.',
      );
    }
  }

  Future<String> fetchRecipientKey(String email) async {
    final response = await _request(
      'GET',
      '/api/v1/shares/key?email=${Uri.encodeQueryComponent(email)}',
    );
    if (response.statusCode != 200) _fail(response, 'Recipient has no key');
    return (jsonDecode(response.body) as Map<String, dynamic>)['public_key']
        as String;
  }

  Future<List<int>> newContentKey() async =>
      List<int>.generate(32, (_) => Random.secure().nextInt(256));

  Future<String> encryptBytes(List<int> bytes, List<int> key) async {
    final box = await _aead.encrypt(bytes, secretKey: SecretKey(key));
    return jsonEncode({
      'nonce': base64Encode(box.nonce),
      'cipher': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  Future<List<int>> decryptBytes(String encoded, List<int> key) async {
    final map = jsonDecode(encoded) as Map<String, dynamic>;
    final box = SecretBox(
      base64Decode(map['cipher'] as String),
      nonce: base64Decode(map['nonce'] as String),
      mac: Mac(base64Decode(map['mac'] as String)),
    );
    return _aead.decrypt(box, secretKey: SecretKey(key));
  }

  Future<String> wrapForRecipient(
    List<int> contentKey,
    String recipientPublicKey,
  ) async {
    final private = await _storage.read(key: _privateKey);
    if (private == null) throw const SharingException('Identity missing');
    final local = SimpleKeyPairData(
      base64Decode(private),
      publicKey: SimplePublicKey(
        base64Decode(await ensureIdentity()),
        type: KeyPairType.x25519,
      ),
      type: KeyPairType.x25519,
    );
    final shared = await X25519().sharedSecretKey(
      keyPair: local,
      remotePublicKey: SimplePublicKey(
        base64Decode(recipientPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final derived = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(secretKey: shared, info: utf8.encode('syncter-share-v1'));
    final box = await _aead.encrypt(contentKey, secretKey: derived);
    return jsonEncode({
      'sender': await ensureIdentity(),
      'nonce': base64Encode(box.nonce),
      'cipher': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  Future<List<int>> unwrapForRecipient(
    String wrapped,
    String senderPublicKey,
  ) async {
    final private = await _storage.read(key: _privateKey);
    if (private == null) throw const SharingException('Identity missing');
    final local = SimpleKeyPairData(
      base64Decode(private),
      publicKey: SimplePublicKey(
        base64Decode(await ensureIdentity()),
        type: KeyPairType.x25519,
      ),
      type: KeyPairType.x25519,
    );
    final shared = await X25519().sharedSecretKey(
      keyPair: local,
      remotePublicKey: SimplePublicKey(
        base64Decode(senderPublicKey),
        type: KeyPairType.x25519,
      ),
    );
    final derived = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(secretKey: shared, info: utf8.encode('syncter-share-v1'));
    final map = jsonDecode(wrapped) as Map<String, dynamic>;
    final box = SecretBox(
      base64Decode(map['cipher'] as String),
      nonce: base64Decode(map['nonce'] as String),
      mac: Mac(base64Decode(map['mac'] as String)),
    );
    return _aead.decrypt(box, secretKey: derived);
  }

  Future<String> createShare({
    required String kind,
    required String snapshotId,
    required String filePath,
    String recipientEmail = '',
    String wrappedKey = '',
    DateTime? expiresAt,
  }) async {
    final response = await _request(
      'POST',
      '/api/v1/shares',
      body: jsonEncode({
        'kind': kind,
        'snapshot_id': snapshotId,
        'file_path': filePath,
        'recipient_email': recipientEmail,
        'wrapped_key': wrappedKey,
        'expires_at': expiresAt == null
            ? null
            : expiresAt.millisecondsSinceEpoch ~/ 1000,
      }),
    );
    if (response.statusCode != 201) {
      _fail(
        response,
        'Could not create share. Check your connection and try again.',
      );
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['id'] as String;
  }

  Future<void> uploadShare(String id, List<int> bytes) async {
    final response = await _request(
      'PUT',
      '/api/v1/shares/$id/content',
      bodyBytes: bytes,
    );
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not upload share. Check your connection and try again.',
      );
    }
  }

  Future<List<Map<String, dynamic>>> listShares() async {
    final response = await _request('GET', '/api/v1/shares');
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not list shares. Check your connection and try again.',
      );
    }
    return ((jsonDecode(response.body) as Map<String, dynamic>)['shares']
            as List)
        .cast<Map<String, dynamic>>();
  }

  Future<List<int>> downloadShare(String id) async {
    final response = await _request('GET', '/api/v1/shares/$id/download');
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not download share. Check your connection and try again.',
      );
    }
    return response.bodyBytes;
  }

  Future<({String name, List<int> bytes})> importPublicLink(String link) async {
    final uri = Uri.parse(link);
    final segments = uri.pathSegments;
    final shareIndex = segments.indexOf('shares');
    if (shareIndex < 0 || shareIndex + 1 >= segments.length) {
      throw const SharingException('Invalid share link');
    }
    final id = segments[shareIndex + 1];
    final key = uri.fragment.startsWith('key=')
        ? uri.fragment.substring(4)
        : '';
    if (key.isEmpty) throw const SharingException('Share link has no key');
    final response = await http.get(
      Uri.parse('${sync.serverUrl}/api/v1/shares/$id/download'),
    );
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not download share. Check your connection and try again.',
      );
    }
    final payload = utf8.decode(response.bodyBytes);
    final clear = await decryptBytes(payload, base64Url.decode(key));
    final name = uri.queryParameters['name'] ?? 'shared-file';
    return (name: name, bytes: clear);
  }

  Future<void> revokeShare(String id) async {
    final response = await _request('DELETE', '/api/v1/shares/$id');
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not revoke share. Check your connection and try again.',
      );
    }
  }

  Future<http.Response> _request(
    String method,
    String path, {
    String? body,
    List<int>? bodyBytes,
  }) async {
    final token = await sync.getAuthToken();
    if (token == null || token.isEmpty) {
      throw const SharingException('Sign in before sharing.');
    }
    final request = http.Request(method, Uri.parse('${sync.serverUrl}$path'))
      ..headers['Authorization'] = 'Bearer $token';
    if (body != null) request.body = body;
    if (bodyBytes != null) request.bodyBytes = bodyBytes;
    return http.Client().send(request).then(http.Response.fromStream);
  }

  Never _fail(http.Response response, String fallback) {
    var message = fallback;
    try {
      message =
          ((jsonDecode(response.body) as Map<String, dynamic>)['error'] ??
                  fallback)
              .toString();
    } catch (_) {}
    throw SharingException(message);
  }
}

@riverpod
SharingService sharingService(Ref ref) =>
    SharingService(ref.watch(syncClientServiceProvider));

/// Maps a sharing failure to copy that names the next step.
///
/// Known server messages are already written for people; everything else uses
/// the shared error mapper so a stack trace never reaches the screen.
String sharingErrorMessage(
  Object error, {
  String fallback =
      'Sharing could not be completed. Check your connection and try again.',
}) {
  if (error is SharingException) {
    const known = {
      'Sign in before sharing.',
      'Invalid share link',
      'Share link has no key',
      'Share not found',
      'Share is no longer available',
      'Share content is not ready',
      'Not authorized',
      'Not the share owner',
      'File is empty.',
    };
    if (known.contains(error.message)) return error.message;
  }
  return uiErrorMessage(error, fallback: fallback);
}
