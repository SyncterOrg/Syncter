import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/core/ffi/repository.dart';

void main() {
  tearDown(() {
    FFIBridge.debugSyncCallOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<FfiException> failure(
    String error, {
    TargetPlatform platform = TargetPlatform.iOS,
    String code = 'REPO_ERROR',
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    FFIBridge.debugSyncCallOverride = (name, input) => {
      'success': false,
      'code': code,
      'error': error,
      'retryable': true,
    };
    try {
      await FFIRepository().connect('nas', '/backups');
    } on FfiException catch (error) {
      return error;
    }
    fail('the connection went through');
  }

  const noRoute =
      "couldn't connect SSH: dial tcp 192.168.1.10:22: connect: "
      'no route to host';

  test('an iPhone without a way to a home server says why it can be', () async {
    for (final error in [
      noRoute,
      'dial tcp 10.0.0.4:445: connect: no route to host',
      'dial tcp 172.16.0.4:445: connect: no route to host',
      'dial tcp 169.254.3.4:445: connect: no route to host',
      'dial tcp [fe80::1%en0]:22: connect: no route to host',
      'dial tcp [fd12:3456::1]:22: connect: no route to host',
      'dial tcp 192.168.1.5:0->192.168.1.10:22: connect: no route to host',
      'Get "http://nas.local:5005/": dial tcp: lookup nas.local: no such host',
    ]) {
      final failed = await failure(error);
      expect(failed.code, 'LOCAL_NETWORK_DENIED', reason: error);
      expect(failed.retryable, isTrue, reason: error);
    }
  });

  test('other addresses and errors keep their code', () async {
    for (final error in [
      'dial tcp 203.0.113.7:22: connect: no route to host',
      'dial tcp 172.32.0.4:22: connect: no route to host',
      'dial tcp 110.0.0.4:22: connect: no route to host',
      'dial tcp [2001:db8::1]:22: connect: no route to host',
      'dial tcp 192.168.1.10:22: connect: connection refused',
      'dial tcp: lookup nas.example.com on 192.168.1.1:53: no such host',
    ]) {
      expect((await failure(error)).code, 'REPO_ERROR', reason: error);
    }
    expect((await failure(noRoute, code: 'CANCELLED')).code, 'CANCELLED');
  });

  test('only an iPhone has this setting', () async {
    for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
      final failed = await failure(noRoute, platform: platform);
      expect(failed.code, 'REPO_ERROR', reason: '$platform');
    }
  });
}
