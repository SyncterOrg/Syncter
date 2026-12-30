import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart' show FfiException;
import 'package:syncter/src/features/account/data/passkey_platform_base.dart';
import 'package:syncter/src/features/account/data/passkey_platform_browser.dart';

/// Plays the browser with the page go/cmd/server/passkey_page.html.
class _Browser {
  final opened = <Uri>[];
  late Uri page;
  late Map<String, dynamic> request;

  Future<bool> open(Uri address) async {
    opened.add(address);
    final answer = await _get(address);
    page = Uri.parse(answer.headers.value(HttpHeaders.locationHeader)!);
    request =
        jsonDecode(utf8.decode(_bytes(page.fragment))) as Map<String, dynamic>;
    return true;
  }

  Future<int> answer(Map<String, dynamic> answer) async {
    final pair = await X25519().newKeyPair();
    final mine = (await pair.extractPublicKey()).bytes;
    final theirs = _bytes(request['key'] as String);
    final secret = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: await X25519().sharedSecretKey(
        keyPair: pair,
        remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519),
      ),
      nonce: [...mine, ...theirs],
      info: utf8.encode('syncter passkey answer'),
    );
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode(answer)),
      secretKey: secret,
    );
    return send(_text(mine), _text(box.concatenation()));
  }

  Future<int> send(String key, String answer) async {
    final address = Uri.http(
      '127.0.0.1:${request['port']}',
      request['path'] as String,
      {'key': key, 'answer': answer},
    );
    return (await _get(address)).statusCode;
  }

  static Future<HttpClientResponse> _get(Uri address) async {
    final get = await HttpClient().getUrl(address);
    get.followRedirects = false;
    return get.close();
  }

  static List<int> _bytes(String text) =>
      base64Url.decode(base64Url.normalize(text));
  static String _text(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
}

void main() {
  // No Flutter test binding: it would answer every HTTP call with 400.
  const options = {
    'publicKey': {'challenge': 'YQ', 'rpId': 'syncter.test'},
  };
  late _Browser browser;
  late BrowserPasskeyPlatform platform;
  late PasskeyAbort abort;

  setUp(() {
    browser = _Browser();
    abort = PasskeyAbort();
    platform = BrowserPasskeyPlatform(
      () async => 'https://api.syncter.test',
      open: browser.open,
    );
  });

  Future<void> untilOpen() async {
    while (abort.waiting.value == null || browser.opened.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  test('the page gets the request, and its answer comes back', () async {
    final result = platform.authenticate(options, abort);
    await untilOpen();

    expect(
      browser.page.replace(fragment: '').toString(),
      startsWith('https://api.syncter.test/passkey'),
    );
    expect(browser.request['create'], false);
    expect(browser.request['publicKey'], options['publicKey']);
    // The short address says nothing about the request.
    expect(browser.opened.single.toString().length, lessThan(60));

    expect(
      await browser.answer({
        'credential': {'id': 'key'},
      }),
      200,
    );
    expect(await result, {'id': 'key'});
    expect(abort.waiting.value, isNull);
  });

  test(
    'an address leads to the page once; opening again makes a new one',
    () async {
      final result = platform.register(options, abort);
      await untilOpen();
      expect((await _Browser._get(browser.opened.single)).statusCode, 404);

      await (abort.waiting.value! as BrowserWait).reopen();
      expect(browser.opened.toSet(), hasLength(2));
      expect(browser.request['create'], true);
      await browser.answer({
        'credential': {'id': 'key'},
      });
      expect(await result, {'id': 'key'});
    },
  );

  test('an answer from somebody else is ignored', () async {
    final result = platform.authenticate(options, abort);
    await untilOpen();
    final wrong = _Browser._text(List.filled(32, 7));
    expect(await browser.send(wrong, _Browser._text(List.filled(60, 1))), 404);
    expect(await browser.send('', ''), 404);

    await browser.answer({
      'credential': {'id': 'key'},
    });
    expect(await result, {'id': 'key'});
  });

  test('a failure on the page keeps its code', () async {
    final result = platform.register(options, abort);
    final failed = expectLater(
      result,
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'passkey_exists'),
      ),
    );
    await untilOpen();
    await browser.answer({'error': 'passkey_exists'});
    await failed;
  });

  test('a cancel answers null and closes the address', () async {
    final result = platform.authenticate(options, abort);
    await untilOpen();
    abort.abort();
    expect(await result, isNull);
    await expectLater(
      browser.answer({
        'credential': {'id': 'late'},
      }),
      throwsA(isA<SocketException>()),
    );
  });

  test('a browser that does not open says so', () async {
    await expectLater(
      BrowserPasskeyPlatform(
        () async => 'https://api.syncter.test',
        open: (_) async => false,
      ).authenticate(options, abort),
      throwsA(
        isA<FfiException>().having((e) => e.code, 'code', 'browser_not_opened'),
      ),
    );
  });
}
