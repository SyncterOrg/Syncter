import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';

void main() {
  group('credential mirror payload', () {
    test('never includes a restic repository password', () {
      final payload = SyncClientService.buildOAuthCredentialPayload(
        provider: 'google',
        remoteName: 'google_1234',
        rcloneConfig: '{"type":"drive"}',
        repositoryName: 'Documents backup',
        repositoryPath: 'Syncter/Documents',
        repositoryType: 'rclone',
        oauthToken: 'access-token',
        refreshToken: 'refresh-token',
      );

      expect(payload.containsKey('repositoryPassword'), isFalse);
      expect(jsonEncode(payload), isNot(contains('repositoryPassword')));

      // The rest of the wire payload is preserved.
      expect(payload, containsPair('provider', 'google'));
      expect(payload, containsPair('remoteName', 'google_1234'));
      expect(payload, containsPair('rcloneConfig', '{"type":"drive"}'));
      expect(payload, containsPair('oauthToken', 'access-token'));
      expect(payload, containsPair('refreshToken', 'refresh-token'));
      expect(payload, containsPair('repositoryName', 'Documents backup'));
      expect(payload, containsPair('repositoryPath', 'Syncter/Documents'));
      expect(payload, containsPair('repositoryType', 'rclone'));
      expect(payload.containsKey('backupConfig'), isFalse);
    });

    test('keeps the optional backup config', () {
      final payload = SyncClientService.buildOAuthCredentialPayload(
        provider: 'onedrive',
        remoteName: 'onedrive_1234',
        rcloneConfig: '{"type":"onedrive"}',
        repositoryName: 'Photos',
        repositoryPath: 'Syncter/Photos',
        repositoryType: 'rclone',
        backupConfig: const {
          'paths': ['/Users/me/Photos'],
        },
      );

      expect(payload['backupConfig'], const {
        'paths': ['/Users/me/Photos'],
      });
      expect(payload, containsPair('oauthToken', ''));
      expect(payload, containsPair('refreshToken', ''));
      expect(payload.containsKey('repositoryPassword'), isFalse);
    });
  });
}
