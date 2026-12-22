import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/sharing/data/sharing_service.dart';

class _Sync extends SyncClientService {
  _Sync(AppDatabase database, String url)
    : super(database: database, serverUrl: url);

  @override
  Future<String?> getAuthToken() async => 'token';
}

/// The share routes of the sync server, for one person's shares.
class _Server {
  _Server._(this._http) {
    _http.listen(_answer);
  }

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _http;

  /// What the account's devices published, the newest first.
  final keys = <String>[];

  /// An older server answers with the newest key alone.
  bool oneKeyOnly = false;
  bool refuseUploads = false;
  final shares = <String, Map<String, dynamic>>{};
  final contents = <String, Uint8List>{};
  final requests = <String>[];
  final tokens = <String?>[];

  String get url => 'http://127.0.0.1:${_http.port}';

  Future<void> close() => _http.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final body = await request.fold(
      BytesBuilder(),
      (all, part) => all..add(part),
    );
    requests.add('${request.method} ${request.uri.path}');
    tokens.add(request.headers.value('authorization'));
    final path = request.uri.pathSegments.skip(3).toList();
    final response = request.response;
    Object? answer;
    switch ((request.method, path)) {
      case ('PUT', ['key']):
        keys.insert(
          0,
          (jsonDecode(utf8.decode(body.takeBytes())) as Map)['public_key']
              as String,
        );
        answer = {'success': true};
      case ('GET', ['key']):
        answer = {
          'email': 'sam@example.com',
          'public_key': keys.first,
          if (!oneKeyOnly) 'public_keys': keys,
        };
      case ('POST', []):
        final id = 'share-${shares.length + 1}';
        shares[id] = {
          ...jsonDecode(utf8.decode(body.takeBytes())) as Map<String, dynamic>,
          'id': id,
        };
        response.statusCode = 201;
        answer = {'id': id};
      case ('PUT', [_, 'content']) when refuseUploads:
        response.statusCode = 413;
        answer = {'error': 'Share storage quota exceeded'};
      case ('PUT', [final id, 'content']):
        contents[id] = body.takeBytes();
        answer = {'success': true};
      case ('GET', [final id, 'download']):
        response.add(contents[id]!);
      case ('DELETE', [final id]):
        shares.remove(id);
        answer = {'success': true};
      default:
        response.statusCode = 404;
        answer = {'error': 'Share not found'};
    }
    if (answer != null) response.write(jsonEncode(answer));
    await response.close();
  }
}

void main() {
  late AppDatabase database;
  late Directory folder;
  late _Server server;
  final expiresAt = DateTime(2030);

  setUp(() async {
    database = AppDatabase.test(NativeDatabase.memory());
    folder = Directory.systemTemp.createTempSync('syncter-share-test-');
    server = await _Server.start();
  });

  tearDown(() async {
    await server.close();
    await database.close();
    folder.deleteSync(recursive: true);
  });

  SharingService device(String name, {String? url, int? maxFileBytes}) =>
      SharingService(
        _Sync(database, url ?? server.url),
        file: () async => File('${folder.path}/$name.json'),
        linux: true,
        maxFileBytes: maxFileBytes,
      );

  ShareSource source(String name, List<int> bytes) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
    return (name: name, path: file.path, bytes: null);
  }

  test('a share opens on every device of the person it is for', () async {
    final phone = device('phone');
    final laptop = device('laptop');
    await phone.publishIdentity();
    await laptop.publishIdentity();

    final link = await device('sender').shareFile(
      source('Taxes.pdf', [1, 2, 3, 4]),
      recipientEmail: 'sam@example.com',
      expiresAt: expiresAt,
    );

    expect(link, isNull);
    final share = server.shares.values.single;
    for (final other in [phone, laptop]) {
      final opened = await other.openAccountShare(share);
      expect(opened.name, 'Taxes.pdf');
      expect(opened.bytes, [1, 2, 3, 4]);
    }
    await expectLater(
      device('stranger').openAccountShare(share),
      throwsA(
        isA<SharingException>().having(
          sharingErrorMessage,
          'message',
          "This share can't be opened on this device. Ask for a new share.",
        ),
      ),
    );
  });

  test('a server that knows one key per person still works', () async {
    server.oneKeyOnly = true;
    final phone = device('phone');
    await phone.publishIdentity();

    await device('sender').shareFile(
      source('Taxes.pdf', [1, 2, 3]),
      recipientEmail: 'sam@example.com',
      expiresAt: expiresAt,
    );

    final share = server.shares.values.single;
    expect((jsonDecode(share['wrapped_key'] as String) as Map).keys, [
      'sender',
      'nonce',
      'cipher',
      'mac',
    ], reason: 'the shape an older app reads');
    expect((await phone.openAccountShare(share)).bytes, [1, 2, 3]);
  });

  test(
    'a public link carries the name where only its holder reads it',
    () async {
      final link = await device(
        'sender',
      ).shareFile(source('Söme file (1).pdf', [5, 6, 7]), expiresAt: expiresAt);

      expect(
        link,
        startsWith('${server.url}/api/v1/shares/share-1/download#key='),
      );
      expect(Uri.parse(link!).query, isEmpty);
      expect(
        utf8.decode(server.contents['share-1']!),
        isNot(contains('file (1)')),
      );

      final opened = await device('other').importPublicLink(link);
      expect(opened.name, 'Söme file (1).pdf');
      expect(opened.bytes, [5, 6, 7]);
    },
  );

  test('a link opens on the server it names, without this account', () async {
    final link = await device('sender')
        .shareFile(source('Taxes.pdf', [1]), expiresAt: expiresAt);
    final otherServer = await _Server.start();
    addTearDown(otherServer.close);
    server.tokens.clear();

    final opened = await device(
      'other',
      url: otherServer.url,
    ).importPublicLink(link!);

    expect(opened.bytes, [1]);
    expect(otherServer.requests, isEmpty);
    expect(server.tokens, [null]);
  });

  test('a link from an older app still opens', () async {
    final key = List.filled(32, 9);
    final box = await AesGcm.with256bits().encrypt([
      4,
      2,
    ], secretKey: SecretKey(key));
    server.contents['old'] = utf8.encode(
      jsonEncode({
        'nonce': base64Encode(box.nonce),
        'cipher': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      }),
    );
    final link =
        '${server.url}/api/v1/shares/old/download'
        '?name=..%2F..%2FOld.txt#key=${base64UrlEncode(key)}';

    final opened = await device('other').importPublicLink(link);

    expect(opened.name, 'Old.txt', reason: 'only the last part is a name');
    expect(opened.bytes, [4, 2]);
  });

  test('a file across many pieces comes back as it was', () async {
    final bytes = Uint8List.fromList(
      List.generate((3 << 16) * 2 + 7, (i) => i * 31 % 256),
    );
    final link = await device('sender').shareFile((
      name: 'big.bin',
      path: null,
      bytes: bytes,
    ), expiresAt: expiresAt);
    expect((await device('other').importPublicLink(link!)).bytes, bytes);
  });

  test('a file above the limit is refused before anything is sent', () async {
    await expectLater(
      device('sender', maxFileBytes: 1 << 20).shareFile(
        source('big.bin', Uint8List((1 << 20) + 1)),
        expiresAt: expiresAt,
      ),
      throwsA(
        isA<SharingException>().having(
          sharingErrorMessage,
          'message',
          'This file is too large to share. '
              'This device can share files up to 1 MB.',
        ),
      ),
    );
    expect(server.requests, isEmpty);
  });

  test('a share this device could not hold is refused before the download '
      'is read', () async {
    final link = await device('sender')
        .shareFile(source('big.bin', Uint8List(2 << 20)), expiresAt: expiresAt);
    await expectLater(
      device('other', maxFileBytes: 1 << 20).importPublicLink(link!),
      throwsA(
        isA<SharingException>().having(
          sharingErrorMessage,
          'message',
          'This file is too large to open on this device. '
              'It can open files up to 1 MB.',
        ),
      ),
    );
  });

  test('a failed upload leaves no empty share behind', () async {
    server.refuseUploads = true;
    await expectLater(
      device('sender').shareFile(source('a.txt', [1]), expiresAt: expiresAt),
      throwsA(
        isA<SharingException>().having(
          sharingErrorMessage,
          'message',
          'There is no room left for this file. '
              'Revoke a share you no longer need, then try again.',
        ),
      ),
    );
    expect(server.requests.last, 'DELETE /api/v1/shares/share-1');
    expect(server.shares, isEmpty);
  });

  test('the state of a share', () {
    final past = DateTime.now().subtract(const Duration(days: 1));
    final future = DateTime.now().add(const Duration(days: 1));
    expect(shareStateOf({'id': 'a'}), ShareState.active);
    expect(
      shareStateOf({'expires_at': future.toUtc().toIso8601String()}),
      ShareState.active,
    );
    expect(
      shareStateOf({'expires_at': past.toUtc().toIso8601String()}),
      ShareState.expired,
    );
    expect(shareStateOf({'ready': false}), ShareState.unfinished);
    expect(
      shareStateOf({'ready': false, 'revoked_at': past.toIso8601String()}),
      ShareState.revoked,
    );
  });
}
