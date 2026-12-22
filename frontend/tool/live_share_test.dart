import 'dart:convert';
import 'dart:io' show stdout;
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

Future<Map<String, dynamic>> _json(http.Response response, int code) async {
  if (response.statusCode != code) {
    throw 'HTTP ${response.statusCode}: ${response.body}';
  }
  return jsonDecode(response.body) as Map<String, dynamic>;
}

Future<void> main(List<String> args) async {
  final base = args.isEmpty ? 'http://127.0.0.1:18080' : args.first;
  final aead = AesGcm.with256bits();
  final a = await X25519().newKeyPair();
  final b = await X25519().newKeyPair();
  final aPub = await a.extractPublicKey();
  final bPub = await b.extractPublicKey();

  final aSignup = await _json(
    await http.post(
      Uri.parse('$base/api/v1/auth/signup'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': 'a${DateTime.now().microsecondsSinceEpoch}@test.local',
        'password': 'password-123456',
      }),
    ),
    201,
  );
  final bSignup = await _json(
    await http.post(
      Uri.parse('$base/api/v1/auth/signup'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': 'b${DateTime.now().microsecondsSinceEpoch}@test.local',
        'password': 'password-123456',
      }),
    ),
    201,
  );
  final aToken = aSignup['token'] as String;
  final bToken = bSignup['token'] as String;
  final aEmail = aSignup['email'] as String;
  final bEmail = bSignup['email'] as String;

  for (final entry in [
    (aToken, base64Encode(aPub.bytes)),
    (bToken, base64Encode(bPub.bytes)),
  ]) {
    await _json(
      await http.put(
        Uri.parse('$base/api/v1/shares/key'),
        headers: {
          'Authorization': 'Bearer ${entry.$1}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'public_key': entry.$2}),
      ),
      200,
    );
  }

  final contentKey = List<int>.generate(
    32,
    (_) => Random.secure().nextInt(256),
  );
  final clear = utf8.encode('hello encrypted share');
  final contentBox = await aead.encrypt(
    clear,
    secretKey: SecretKey(contentKey),
  );
  final encrypted = jsonEncode({
    'nonce': base64Encode(contentBox.nonce),
    'cipher': base64Encode(contentBox.cipherText),
    'mac': base64Encode(contentBox.mac.bytes),
  });

  final shared = await X25519().sharedSecretKey(
    keyPair: a,
    remotePublicKey: bPub,
  );
  final derived = await Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  ).deriveKey(secretKey: shared, info: utf8.encode('syncter-share-v1'));
  final keyBox = await aead.encrypt(contentKey, secretKey: derived);
  final wrapped = jsonEncode({
    'sender': base64Encode(aPub.bytes),
    'wraps': [
      {
        'nonce': base64Encode(keyBox.nonce),
        'cipher': base64Encode(keyBox.cipherText),
        'mac': base64Encode(keyBox.mac.bytes),
      },
    ],
  });

  final share = await _json(
    await http.post(
      Uri.parse('$base/api/v1/shares'),
      headers: {
        'Authorization': 'Bearer $aToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'kind': 'account',
        'snapshot_id': 'snap',
        'file_path': 'hello.txt',
        'recipient_email': bEmail,
        'wrapped_key': wrapped,
      }),
    ),
    201,
  );
  final id = share['id'] as String;
  await _json(
    await http.put(
      Uri.parse('$base/api/v1/shares/$id/content'),
      headers: {'Authorization': 'Bearer $aToken'},
      body: encrypted,
    ),
    200,
  );

  final list = await _json(
    await http.get(
      Uri.parse('$base/api/v1/shares'),
      headers: {'Authorization': 'Bearer $bToken'},
    ),
    200,
  );
  final received = (list['shares'] as List).firstWhere((e) => e['id'] == id);
  final receivedWrapped = jsonDecode(received['wrapped_key'] as String) as Map;
  final senderPub = SimplePublicKey(
    base64Decode(receivedWrapped['sender'] as String),
    type: KeyPairType.x25519,
  );
  final sharedB = await X25519().sharedSecretKey(
    keyPair: b,
    remotePublicKey: senderPub,
  );
  final derivedB = await Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  ).deriveKey(secretKey: sharedB, info: utf8.encode('syncter-share-v1'));
  final wrap = (receivedWrapped['wraps'] as List).single as Map;
  final unwrappedBox = SecretBox(
    base64Decode(wrap['cipher'] as String),
    nonce: base64Decode(wrap['nonce'] as String),
    mac: Mac(base64Decode(wrap['mac'] as String)),
  );
  final unwrapped = await aead.decrypt(unwrappedBox, secretKey: derivedB);
  final download = await http.get(
    Uri.parse('$base/api/v1/shares/$id/download'),
    headers: {'Authorization': 'Bearer $bToken'},
  );
  if (download.statusCode != 200) throw 'download ${download.statusCode}';
  final payload = jsonDecode(utf8.decode(download.bodyBytes)) as Map;
  final clearBox = SecretBox(
    base64Decode(payload['cipher'] as String),
    nonce: base64Decode(payload['nonce'] as String),
    mac: Mac(base64Decode(payload['mac'] as String)),
  );
  final decrypted = await aead.decrypt(
    clearBox,
    secretKey: SecretKey(unwrapped),
  );
  if (utf8.decode(decrypted) != 'hello encrypted share') {
    throw 'decrypted content mismatch';
  }
  final publicShare = await _json(
    await http.post(
      Uri.parse('$base/api/v1/shares'),
      headers: {
        'Authorization': 'Bearer $aToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'kind': 'public',
        'snapshot_id': 'snap',
        'file_path': 'hello-public.txt',
        'wrapped_key': '',
      }),
    ),
    201,
  );
  final publicId = publicShare['id'] as String;
  await _json(
    await http.put(
      Uri.parse('$base/api/v1/shares/$publicId/content'),
      headers: {'Authorization': 'Bearer $aToken'},
      body: encrypted,
    ),
    200,
  );
  final publicDownload = await http.get(
    Uri.parse('$base/api/v1/shares/$publicId/download'),
  );
  if (publicDownload.statusCode != 200) {
    throw 'public download ${publicDownload.statusCode}';
  }
  final publicPayload =
      jsonDecode(utf8.decode(publicDownload.bodyBytes)) as Map;
  final publicBox = SecretBox(
    base64Decode(publicPayload['cipher'] as String),
    nonce: base64Decode(publicPayload['nonce'] as String),
    mac: Mac(base64Decode(publicPayload['mac'] as String)),
  );
  final publicClear = await aead.decrypt(
    publicBox,
    secretKey: SecretKey(contentKey),
  );
  if (utf8.decode(publicClear) != 'hello encrypted share') {
    throw 'public content mismatch';
  }
  stdout.writeln('LIVE SHARE OK: account=$aEmail recipient=$bEmail share=$id');
  stdout.writeln('LIVE PUBLIC LINK OK: share=$publicId');
}
