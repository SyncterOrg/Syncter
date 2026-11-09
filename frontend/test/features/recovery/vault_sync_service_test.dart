import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/vault/vault_models.dart';
import 'package:syncter/src/core/vault/vault_service.dart';
import 'package:syncter/src/core/vault/vault_store.dart';
import 'package:syncter/src/features/recovery/data/vault_sync_service.dart';

void main() {
  test('encrypted vault survives upload and install on a new device', () async {
    final source = VaultService(
      store: MemoryVaultStore(),
      params: VaultKdfParams.test,
    );
    await source.init();
    await source.create(password: 'correct horse battery staple');
    await source.setBackupKey('repo-1', 'repo-key');

    Map<String, dynamic>? stored;
    int generation = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.method == 'PUT' && request.uri.path == '/api/v1/vault') {
        final body = jsonDecode(
          await utf8.decoder.bind(request).join(),
        ) as Map<String, dynamic>;
        stored = body['vault'] as Map<String, dynamic>;
        generation = body['generation'] as int;
        response.write(jsonEncode({'success': true, 'generation': generation}));
      } else if (request.method == 'GET' &&
          request.uri.path == '/api/v1/vault') {
        if (stored == null) {
          response.statusCode = 404;
          response.write(jsonEncode({'error': 'not found'}));
        } else {
          response.write(
            jsonEncode({'vault': stored, 'generation': generation}),
          );
        }
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    addTearDown(() => server.close(force: true));

    final baseUrl = 'http://${server.address.host}:${server.port}';
    final sync = VaultSyncService(
      baseUrl: baseUrl,
      tokenProvider: () async => 'token',
    );
    await sync.upload(source.currentRecord!);

    final downloaded = await sync.download();
    expect(downloaded, isNotNull);

    final target = VaultService(
      store: MemoryVaultStore(),
      params: VaultKdfParams.test,
    );
    await target.init();
    await target.installRecord(downloaded!);
    expect(target.status, VaultStatus.locked);

    await target.unlock('correct horse battery staple');
    expect(target.backupKey('repo-1'), 'repo-key');
  });
}
