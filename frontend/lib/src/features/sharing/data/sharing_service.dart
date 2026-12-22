import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/vault/secure_storage.dart';
import '../../auth/data/sync_client_service.dart';

part 'sharing_service.g.dart';

class SharingException implements Exception {
  const SharingException(this.message) : forPeople = false;

  /// [message] is written for people and shown as it is.
  const SharingException.forPeople(this.message) : forPeople = true;

  final String message;
  final bool forPeople;
  @override
  String toString() => message;
}

/// A file to share: its [path] on this device, or its [bytes] in a browser,
/// which has no paths.
typedef ShareSource = ({String name, String? path, Uint8List? bytes});

/// A share that was opened.
typedef OpenedShare = ({String name, Uint8List bytes});

/// Where a share in the list stands.
enum ShareState {
  active('active'),
  unfinished('not uploaded'),
  expired('expired'),
  revoked('revoked');

  const ShareState(this.label);

  final String label;
}

ShareState shareStateOf(Map<String, dynamic> share) {
  if (share['revoked_at'] != null) return ShareState.revoked;
  final expires = DateTime.tryParse('${share['expires_at']}');
  if (expires != null && !expires.isAfter(DateTime.now())) {
    return ShareState.expired;
  }
  // An older server does not say whether the content arrived.
  return share['ready'] == false ? ShareState.unfinished : ShareState.active;
}

class SharingService {
  SharingService(
    this.sync, {
    FlutterSecureStorage? storage,
    Future<File> Function()? file,
    bool? linux,
    int? maxFileBytes,
  }) : _storage = storage ?? createSecureStorage(file: file, linux: linux),
       _aead = AesGcm.with256bits(),
       maxFileBytes = maxFileBytes ?? _defaultMaxFileBytes;

  static const _privateKey = 'syncter_share_identity_private';
  static const _publicKey = 'syncter_share_identity_public';

  final SyncClientService sync;
  final FlutterSecureStorage _storage;
  final AesGcm _aead;

  /// The largest file this device shares or opens.
  /// shortcut: a share is sealed and sent as one block, which needs about
  /// three times the file's size in memory, until shares go in parts.
  final int maxFileBytes;

  static int get _defaultMaxFileBytes =>
      kIsWeb ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android
      ? 100 << 20
      : 500 << 20;

  /// The identity's public key.
  ///
  /// A pair is generated only when the store answered that the identity is
  /// missing. A store that could not be read — a private file that is
  /// unreadable or damaged, a keyring error — fails with [SharingException]
  /// instead of generating anything: a new key would break every existing
  /// share, and only a record that was read and holds no identity counts as
  /// missing. The private key is written first and the public key last, and
  /// a private key whose public key never landed (a crash between the two
  /// writes) is still one identity — its public key is derived from it — so
  /// a mixed pair never grows into a second identity.
  Future<String> ensureIdentity() async {
    final existingPublic = await _readIdentityValue(_publicKey);
    if (existingPublic != null && existingPublic.isNotEmpty) {
      return existingPublic;
    }
    final existingPrivate = await _readIdentityValue(_privateKey);
    if (existingPrivate != null && existingPrivate.isNotEmpty) {
      final derived = await _publicKeyFromPrivate(existingPrivate);
      await _storage.write(key: _publicKey, value: derived);
      return derived;
    }
    final pair = await X25519().newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    final public = await pair.extractPublicKey();
    final encodedPublic = base64Encode(public.bytes);
    await _storage.write(key: _privateKey, value: base64Encode(privateBytes));
    await _storage.write(key: _publicKey, value: encodedPublic);
    return encodedPublic;
  }

  /// The identity's private key. A read that fails and a missing identity
  /// both fail with the same message instead of surfacing a platform error.
  Future<String> _readPrivateKey() async {
    final value = await _readIdentityValue(_privateKey);
    if (value == null || value.isEmpty) {
      throw const SharingException('Identity missing');
    }
    return value;
  }

  /// Reads one identity key. A store that did not answer must not read as a
  /// missing value: nothing is generated or overwritten then.
  Future<String?> _readIdentityValue(String key) async {
    try {
      return await _storage.read(key: key);
    } on Object {
      throw const SharingException('Identity missing');
    }
  }

  /// The public half of an X25519 private key, for a private key whose
  /// public key write never landed.
  Future<String> _publicKeyFromPrivate(String private) async {
    final pair = await X25519().newKeyPairFromSeed(base64Decode(private));
    final public = await pair.extractPublicKey();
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

  /// The sharing keys of every device the person with [email] uses, the
  /// newest first. An older server knows only the newest one.
  Future<List<String>> fetchRecipientKeys(String email) async {
    final response = await _request(
      'GET',
      '/api/v1/shares/key?email=${Uri.encodeQueryComponent(email)}',
    );
    if (response.statusCode != 200) _fail(response, 'Recipient has no key');
    final answer = jsonDecode(response.body) as Map<String, dynamic>;
    final keys = (answer['public_keys'] as List?)?.cast<String>() ?? const [];
    return keys.isEmpty ? [answer['public_key'] as String] : keys;
  }

  Future<List<int>> newContentKey() async =>
      List<int>.generate(32, (_) => Random.secure().nextInt(256));

  /// Encrypts [file] and its name with [key], away from the screen's thread.
  Future<Uint8List> sealFile(ShareSource file, List<int> key) =>
      compute(_seal, (file, key));

  /// Opens what [sealFile] made. The name is null in a share from an older
  /// app.
  Future<({String? name, Uint8List bytes})> openPayload(
    Uint8List payload,
    List<int> key,
  ) => compute(_open, (payload, key));

  /// Locks [contentKey] so that each device behind [recipientKeys] can open
  /// it. The first one is where an older app looks for the only one.
  Future<String> wrapForRecipient(
    List<int> contentKey,
    List<String> recipientKeys,
  ) async {
    final sender = await ensureIdentity();
    final wraps = [
      for (final recipient in recipientKeys)
        _boxJson(
          await _aead.encrypt(
            contentKey,
            secretKey: await _sharedKeyWith(recipient),
          ),
        ),
    ];
    return jsonEncode({
      'sender': sender,
      ...wraps.first,
      if (wraps.length > 1) 'others': wraps.sublist(1),
    });
  }

  /// Opens a key locked by [wrapForRecipient] with this device's own key.
  Future<List<int>> unwrapForRecipient(String wrapped) async {
    final envelope = jsonDecode(wrapped) as Map<String, dynamic>;
    final shared = await _sharedKeyWith(envelope['sender'] as String);
    for (final wrap in [envelope, ...?envelope['others'] as List?]) {
      try {
        return await _aead.decrypt(
          _boxFrom(wrap as Map<String, dynamic>),
          secretKey: shared,
        );
      } on SecretBoxAuthenticationError {
        // Locked for another device.
      }
    }
    throw const SharingException.forPeople(
      "This share can't be opened on this device. Ask for a new share.",
    );
  }

  Future<SecretKey> _sharedKeyWith(String publicKey) async {
    final public = await ensureIdentity();
    final shared = await X25519().sharedSecretKey(
      keyPair: SimpleKeyPairData(
        base64Decode(await _readPrivateKey()),
        publicKey: SimplePublicKey(
          base64Decode(public),
          type: KeyPairType.x25519,
        ),
        type: KeyPairType.x25519,
      ),
      remotePublicKey: SimplePublicKey(
        base64Decode(publicKey),
        type: KeyPairType.x25519,
      ),
    );
    return Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(secretKey: shared, info: utf8.encode('syncter-share-v1'));
  }

  /// Seals and uploads [file], for the account with [recipientEmail] or for
  /// anyone. Returns the link that opens it, or null for an account.
  Future<String?> shareFile(
    ShareSource file, {
    String? recipientEmail,
    required DateTime expiresAt,
  }) async {
    final size = file.bytes?.length ?? await File(file.path!).length();
    if (size == 0) throw const SharingException('File is empty.');
    if (size > maxFileBytes) {
      throw SharingException.forPeople(
        'This file is too large to share. '
        'This device can share files up to $_limitLabel.',
      );
    }
    final key = await newContentKey();
    final wrapped = recipientEmail == null
        ? ''
        : await wrapForRecipient(key, await fetchRecipientKeys(recipientEmail));
    final payload = await sealFile(file, key);
    final id = await createShare(
      kind: recipientEmail == null ? 'public' : 'account',
      snapshotId: '',
      filePath: file.name,
      recipientEmail: recipientEmail ?? '',
      wrappedKey: wrapped,
      expiresAt: expiresAt,
    );
    try {
      await uploadShare(id, payload);
    } on Object {
      // Without its content the share only fills the list.
      try {
        await revokeShare(id);
      } on Object catch (error) {
        debugPrint('[Sharing] revoke failed: ${error.runtimeType}');
      }
      rethrow;
    }
    if (recipientEmail != null) return null;
    return '${sync.serverUrl}/api/v1/shares/$id/download'
        '#key=${base64UrlEncode(key)}';
  }

  /// Opens a share made for this account, as [listShares] gives it.
  Future<OpenedShare> openAccountShare(Map<String, dynamic> share) async {
    final key = await unwrapForRecipient(
      share['wrapped_key']?.toString() ?? '',
    );
    _checkPayloadSize((share['size'] as num?)?.toInt());
    final opened = await openPayload(
      await downloadShare(share['id'] as String),
      key,
    );
    return (
      name: _fileName(opened.name ?? share['file_path'] as String?),
      bytes: opened.bytes,
    );
  }

  String get _limitLabel => '${maxFileBytes >> 20} MB';

  void _checkPayloadSize(int? size) {
    // The content travels as base64: four bytes for every three.
    if (size == null || size <= maxFileBytes ~/ 3 * 4 + 4096) return;
    throw SharingException.forPeople(
      'This file is too large to open on this device. '
      'It can open files up to $_limitLabel.',
    );
  }

  /// The name comes from another person, so only a plain file name counts.
  static String _fileName(String? name) {
    final last = (name ?? '').split(RegExp(r'[/\\]')).last.trim();
    return last.isEmpty ? 'shared-file' : last;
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

  Future<Uint8List> downloadShare(String id) async {
    final response = await _request('GET', '/api/v1/shares/$id/download');
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not download share. Check your connection and try again.',
      );
    }
    return response.bodyBytes;
  }

  /// Opens a link made by [shareFile]. The file is on the server the link
  /// names, which need not be the one this device uses.
  Future<OpenedShare> importPublicLink(String link) async {
    final uri = Uri.tryParse(link);
    final segments = uri?.pathSegments ?? const [];
    final shareIndex = segments.indexOf('shares');
    if (uri == null ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.host.isEmpty ||
        shareIndex < 0 ||
        shareIndex + 1 >= segments.length) {
      throw const SharingException('Invalid share link');
    }
    final key = uri.fragment.startsWith('key=')
        ? uri.fragment.substring(4)
        : '';
    if (key.isEmpty) throw const SharingException('Share link has no key');
    final response = await _send(
      http.Request(
        'GET',
        Uri(
          scheme: uri.scheme,
          host: uri.host,
          port: uri.port,
          pathSegments: [...segments.take(shareIndex + 2), 'download'],
        ),
      ),
    );
    if (response.statusCode != 200) {
      _fail(
        response,
        'Could not download share. Check your connection and try again.',
      );
    }
    final opened = await openPayload(
      response.bodyBytes,
      base64Url.decode(base64Url.normalize(key)),
    );
    return (
      name: _fileName(opened.name ?? uri.queryParameters['name']),
      bytes: opened.bytes,
    );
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
    return _send(request);
  }

  Future<http.Response> _send(http.Request request) async {
    final client = http.Client();
    try {
      final response = await client.send(request);
      _checkPayloadSize(response.contentLength);
      final body = BytesBuilder(copy: false);
      await for (final part in response.stream) {
        body.add(part);
        _checkPayloadSize(body.length);
      }
      return http.Response.bytes(
        body.takeBytes(),
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    } finally {
      client.close();
    }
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

Map<String, dynamic> _boxJson(SecretBox box) => {
  'nonce': base64Encode(box.nonce),
  'cipher': base64Encode(box.cipherText),
  'mac': base64Encode(box.mac.bytes),
};

SecretBox _boxFrom(Map<String, dynamic> map) => SecretBox(
  base64Decode(map['cipher'] as String),
  nonce: base64Decode(map['nonce'] as String),
  mac: Mac(base64Decode(map['mac'] as String)),
);

/// The payload is a JSON object with `nonce`, `cipher` and `mac` of the
/// content, and since the name is sealed too, `name` with the same three.
Future<Uint8List> _seal((ShareSource, List<int>) job) async {
  final (file, key) = job;
  final secret = SecretKey(key);
  final aead = AesGcm.with256bits();
  final content = await aead.encrypt(
    file.bytes ?? File(file.path!).readAsBytesSync(),
    secretKey: secret,
  );
  final name = await aead.encrypt(utf8.encode(file.name), secretKey: secret);
  final head = jsonEncode({
    'nonce': base64Encode(content.nonce),
    'mac': base64Encode(content.mac.bytes),
    'name': _boxJson(name),
  });
  final start = ascii.encode(
    '${head.substring(0, head.length - 1)},"cipher":"',
  );
  final end = ascii.encode('"}');
  final cipher = content.cipherText;
  final out = Uint8List(
    start.length + (cipher.length + 2) ~/ 3 * 4 + end.length,
  )..setAll(0, start);
  var at = start.length;
  // In pieces: the whole text at once would double the memory it needs.
  const piece = 3 << 16;
  for (var i = 0; i < cipher.length; i += piece) {
    final text = base64Encode(cipher.sublist(i, min(i + piece, cipher.length)));
    out.setAll(at, text.codeUnits);
    at += text.length;
  }
  return out..setAll(at, end);
}

Future<({String? name, Uint8List bytes})> _open(
  (Uint8List, List<int>) job,
) async {
  final (payload, key) = job;
  final secret = SecretKey(key);
  final aead = AesGcm.with256bits();
  final map =
      utf8.decoder.fuse(json.decoder).convert(payload)! as Map<String, dynamic>;
  final name = map['name'];
  return (
    name: name is Map<String, dynamic>
        ? utf8.decode(await aead.decrypt(_boxFrom(name), secretKey: secret))
        : null,
    bytes: Uint8List.fromList(
      await aead.decrypt(_boxFrom(map), secretKey: secret),
    ),
  );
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
    if (error.forPeople) return error.message;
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
    switch (error.message) {
      case 'No such account' || 'Recipient account not found':
        return 'No Syncter account uses this email address.';
      case 'Recipient has not published a sharing key':
        return "This person can't receive shares yet. "
            'Ask them to open Shares in Syncter once.';
      case 'Share storage quota exceeded' || 'Share exceeds the size limit':
        return 'There is no room left for this file. '
            'Revoke a share you no longer need, then try again.';
    }
  }
  return uiErrorMessage(error, fallback: fallback);
}

/// Maps a sharing failure, checking the key file first.
///
/// Only an 'Identity missing' failure can be the private key file refusing
/// to answer, so only that one is re-probed through [damaged]. When the
/// probe confirms damage it returns null and the caller shows the damage
/// banner instead of any text. Every other failure maps exactly as
/// [sharingErrorMessage] does, so every other case keeps its text.
Future<String?> sharingErrorMessageChecked(
  Object error, {
  required Future<bool> Function() damaged,
  String fallback =
      'Sharing could not be completed. Check your connection and try again.',
}) async {
  if (error is SharingException && error.message == 'Identity missing') {
    try {
      if (await damaged()) return null;
    } on Object {
      // A probe that cannot answer leaves the ordinary message in place.
    }
  }
  return sharingErrorMessage(error, fallback: fallback);
}
