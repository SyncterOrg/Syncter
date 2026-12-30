import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import 'passkey_platform_base.dart';

/// The passkey prompt of the person's browser, for a computer whose system has
/// none for this app. The browser opens the server's page `/passkey`
/// (go/cmd/server/passkey_page.html), because it allows a passkey only on the
/// server's own domain, and brings the answer back to an address on this
/// computer. The answer can hold the output that opens the backups, and browsers
/// keep addresses in their history, so it is locked with a key made for this one
/// request.
final class BrowserPasskeyPlatform implements PasskeyPlatform {
  const BrowserPasskeyPlatform(
    this._server, {
    Future<bool> Function(Uri address) open = _openInBrowser,
  }) : _open = open;

  /// The address of the Syncter server.
  final Future<String> Function() _server;
  final Future<bool> Function(Uri address) _open;

  static final _random = Random.secure();

  static Future<bool> _openInBrowser(Uri address) =>
      launchUrl(address, mode: LaunchMode.externalApplication);

  @override
  PasskeyPlatform? get browser => null;

  @override
  Future<Map<String, dynamic>?> register(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _ask(options, abort, create: true);

  @override
  Future<Map<String, dynamic>?> authenticate(
    Map<String, dynamic> options,
    PasskeyAbort abort,
  ) => _ask(options, abort, create: false);

  Future<Map<String, dynamic>?> _ask(
    Map<String, dynamic> options,
    PasskeyAbort abort, {
    required bool create,
  }) async {
    final server = await _server();
    final pair = await X25519().newKeyPair();
    final key = (await pair.extractPublicKey()).bytes;
    final loopback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final answerPath = _token();
    final page = Uri.parse('$server/passkey').replace(
      fragment: _text(
        utf8.encode(
          jsonEncode({
            'create': create,
            'publicKey': options['publicKey'] ?? options,
            'port': loopback.port,
            'path': answerPath,
            'key': _text(key),
          }),
        ),
      ),
    );

    // The request is too long for a command line on Windows, and other programs
    // can read a command line. So the browser gets a short address that works
    // once and leads to the page.
    String? startPath;
    Future<bool> open() {
      final path = startPath = _token();
      return _open(Uri.http('127.0.0.1:${loopback.port}', path));
    }

    final answer = Completer<Map<String, dynamic>?>();
    loopback.listen((request) async {
      final response = request.response;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final path = request.uri.path.substring(1);
      Map<String, dynamic>? opened;
      if (path == startPath) {
        startPath = null;
        await response.redirect(page);
        return;
      }
      if (path == answerPath) opened = await _unlock(request.uri, pair, key);
      response
        ..statusCode = opened == null ? HttpStatus.notFound : HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(
          opened == null
              ? 'This page has expired. Go back to Syncter.'
              : 'Done. You can close this page and go back to Syncter.',
        );
      await response.close();
      if (opened != null && !answer.isCompleted) answer.complete(opened);
    });
    abort.onAbort(() {
      if (!answer.isCompleted) answer.complete();
    });
    try {
      if (!abort.aborted) {
        abort.waiting.value = BrowserWait(open);
        if (!await open()) {
          throw const FfiException(
            "Your browser didn't open. Try again.",
            code: 'browser_not_opened',
          );
        }
      }
      final result = await answer.future;
      final error = result?['error'];
      if (error != null) {
        throw FfiException('The passkey prompt failed.', code: '$error');
      }
      return result?['credential'] as Map<String, dynamic>?;
    } finally {
      abort.waiting.value = null;
      await loopback.close(force: true);
    }
  }

  /// The page's answer, or null when it is not from the page that [_ask] opened.
  static Future<Map<String, dynamic>?> _unlock(
    Uri address,
    SimpleKeyPair pair,
    List<int> key,
  ) async {
    try {
      final theirs = _bytes(address.queryParameters['key']!);
      final shared = await X25519().sharedSecretKey(
        keyPair: pair,
        remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519),
      );
      final secret = await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
          .deriveKey(
            secretKey: shared,
            nonce: [...theirs, ...key],
            info: utf8.encode('syncter passkey answer'),
          );
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox.fromConcatenation(
          _bytes(address.queryParameters['answer']!),
          nonceLength: 12,
          macLength: 16,
        ),
        secretKey: secret,
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } on Object catch (error) {
      debugPrint('[Passkey] not an answer: ${error.runtimeType}');
      return null;
    }
  }

  static String _token() =>
      _text(List.generate(16, (_) => _random.nextInt(256)));

  static String _text(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static List<int> _bytes(String text) =>
      base64Url.decode(base64Url.normalize(text));
}
