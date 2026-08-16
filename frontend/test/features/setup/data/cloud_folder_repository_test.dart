import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:syncter/src/features/setup/data/cloud_folder_repository.dart';
import 'package:syncter/src/features/setup/data/oauth_service.dart';
import 'package:syncter/src/features/setup/domain/cloud_folder.dart';

void main() {
  test('CloudFolder joins provider paths without duplicate separators', () {
    expect(
      CloudFolder.joinPath('/Documents/', '/Syncter'),
      '/Documents/Syncter',
    );
    expect(CloudFolder.joinPath('', 'Syncter'), 'Syncter');
  });

  group('CloudFolderRepository contract', () {
    test('Google adapter maps API IDs separately from rclone paths', () async {
      final requests = <http.Request>[];
      final repository = GoogleDriveFolderRepository(
        MockClient((request) async {
          requests.add(request);
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'drive-id-123', 'name': 'Backups'},
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({'id': 'drive-id-456', 'name': 'Created'}),
            200,
          );
        }),
        apiBaseUrl: 'https://google.test/drive/v3',
      );

      final folders = await repository.listFolders(accessToken: 'token');
      final created = await repository.createFolder(
        accessToken: 'token',
        name: 'Created',
        parent: folders.single,
      );

      expect(folders.single.id, 'drive-id-123');
      expect(folders.single.path, 'Backups');
      expect(created.path, 'Backups/Created');
      expect(jsonDecode(requests.last.body)['parents'], <String>[
        'drive-id-123',
      ]);
      expect(requests, hasLength(2));
      expect(requests.first.headers['authorization'], 'Bearer token');
    });

    test('OneDrive adapter accepts create status and returns a path', () async {
      final repository = OneDriveFolderRepository(
        MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'value': [
                  {'id': 'item-id', 'name': 'Documents'},
                ],
              }),
              200,
            );
          }
          expect(request.url.path, contains('/items/parent-id/children'));
          return http.Response(
            jsonEncode({'id': 'new-item-id', 'name': 'Syncter'}),
            201,
          );
        }),
        apiBaseUrl: 'https://graph.test/v1.0',
      );

      final folders = await repository.listFolders(accessToken: 'token');
      final created = await repository.createFolder(
        accessToken: 'token',
        name: 'Syncter',
        parent: const CloudFolder(
          id: 'parent-id',
          name: 'Parent',
          path: 'Parent',
        ),
      );

      expect(folders.single.path, 'Documents');
      expect(created.id, 'new-item-id');
      expect(created.path, 'Parent/Syncter');
    });

    test('Dropbox adapter preserves its provider path', () async {
      final repository = DropboxFolderRepository(
        MockClient((request) async {
          if (request.url.path.endsWith('/list_folder')) {
            return http.Response(
              jsonEncode({
                'entries': [
                  {
                    '.tag': 'folder',
                    'name': 'Photos',
                    'path_display': '/Photos',
                  },
                ],
              }),
              200,
            );
          }
          expect(jsonDecode(request.body)['path'], '/Photos/Syncter');
          return http.Response(
            jsonEncode({
              'metadata': {
                'id': 'dropbox-id',
                'name': 'Syncter',
                'path_display': '/Photos/Syncter',
              },
            }),
            200,
          );
        }),
        apiBaseUrl: 'https://dropbox.test/2',
      );

      final folders = await repository.listFolders(accessToken: 'token');
      final created = await repository.createFolder(
        accessToken: 'token',
        name: 'Syncter',
        parent: folders.single,
      );

      expect(folders.single.path, '/Photos');
      expect(created.path, '/Photos/Syncter');
    });

    test('all adapters report rejected tokens consistently', () async {
      final repositories = <CloudFolderRepository>[
        GoogleDriveFolderRepository(
          MockClient((_) async => http.Response('denied', 401)),
          apiBaseUrl: 'https://google.test',
        ),
        OneDriveFolderRepository(
          MockClient((_) async => http.Response('denied', 401)),
          apiBaseUrl: 'https://onedrive.test',
        ),
        DropboxFolderRepository(
          MockClient((_) async => http.Response('denied', 401)),
          apiBaseUrl: 'https://dropbox.test',
        ),
      ];

      for (final repository in repositories) {
        expect(
          () => repository.listFolders(accessToken: 'expired'),
          throwsA(
            isA<OAuthApiException>().having(
              (error) => error.authRejected,
              'authRejected',
              isTrue,
            ),
          ),
        );
      }
    });
  });
}
