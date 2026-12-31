import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

  bool refuseUploads = false;
  bool agreed = true;
  final reports = <String>[];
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
        answer = {'email': 'sam@example.com', 'public_keys': keys};
      case ('PUT', ['terms']):
        agreed = true;
        answer = {'accepted': true};
      case ('POST', []) when !agreed:
        response.statusCode = 403;
        answer = {'code': 'terms_required', 'error': 'Agree to the terms'};
      case ('POST', [_, 'report']):
        reports.add(utf8.decode(body.takeBytes()));
        answer = {'reported': true};
      case ('POST', [_, 'block']):
        answer = {'id': 'sam'};
      case ('GET', ['blocks']):
        answer = {
          'blocks': [
            {'id': 'sam', 'email': 'sam@example.com'},
          ],
        };
      case ('DELETE', ['blocks', 'sam']):
        answer = {'success': true};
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

  test('only the last part of a sealed name counts', () async {
    final link = await device('sender').shareFile((
      name: '../../Notes.txt',
      path: null,
      bytes: Uint8List.fromList([4, 2]),
    ), expiresAt: expiresAt);

    final opened = await device('other').importPublicLink(link!);

    expect(opened.name, 'Notes.txt');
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

  test('the terms, a report and a block reach the server', () async {
    final service = device('sender');
    server.agreed = false;
    Future<String?> share() =>
        service.shareFile(source('a.txt', [1]), expiresAt: expiresAt);
    await expectLater(
      share(),
      throwsA(
        isA<SharingException>().having((e) => e.needsTerms, 'terms', isTrue),
      ),
    );
    await service.acceptTerms();
    final link = await share();

    await service.reportShare(
      service.shareIdOfLink(link!),
      ShareReportReason.malware,
    );
    expect(server.requests.last, 'POST /api/v1/shares/share-1/report');
    expect(server.reports, ['{"reason":"malware"}']);
    expect(await service.blockSender('share-1'), 'sam');
    expect(await service.blockedPeople(), [
      (id: 'sam', email: 'sam@example.com'),
    ]);
    await service.unblock('sam');
    expect(server.requests.last, 'DELETE /api/v1/shares/blocks/sam');

    // A link must not send the report, with this account's token, elsewhere.
    for (final id in ['x%2F..%2F..%2Fsession%2Fsign-out%3F', '..', 'a%23b']) {
      expect(
        () => service.shareIdOfLink('${server.url}/api/v1/shares/$id/download'),
        throwsA(isA<SharingException>()),
        reason: id,
      );
    }
  });

  test('the state of a share', () {
    final past = DateTime.now().subtract(const Duration(days: 1));
    final future = DateTime.now().add(const Duration(days: 1));
    expect(shareStateOf({'ready': true}), ShareState.active);
    expect(
      shareStateOf({
        'ready': true,
        'expires_at': future.toUtc().toIso8601String(),
      }),
      ShareState.active,
    );
    expect(
      shareStateOf({
        'ready': true,
        'expires_at': past.toUtc().toIso8601String(),
      }),
      ShareState.expired,
    );
    expect(shareStateOf({'ready': false}), ShareState.unfinished);
    expect(
      shareStateOf({'ready': false, 'revoked_at': past.toIso8601String()}),
      ShareState.revoked,
    );
  });

  test('the limit of shares with one person keeps the text of the server', () {
    const text =
        'You have too many active shares with this person. '
        'Revoke one you no longer need, then try again.';
    expect(sharingErrorMessage(const SharingException(text)), text);
  });
}
