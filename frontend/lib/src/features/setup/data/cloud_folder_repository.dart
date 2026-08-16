import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/config/runtime_config.dart';
import '../domain/cloud_folder.dart';
import 'oauth_service.dart' show OAuthApiException;

part 'cloud_folder_repository.g.dart';

/// The provider-independent folder contract used by setup controllers.
///
/// Provider APIs disagree on URLs, request bodies, status codes, and folder
/// identifiers. Those differences belong in the implementations below; UI
/// and controllers only list and create [CloudFolder] values through this
/// interface.
abstract interface class CloudFolderRepository {
  Future<List<CloudFolder>> listFolders({required String accessToken});

  Future<CloudFolder> createFolder({
    required String accessToken,
    required String name,
    CloudFolder? parent,
  });
}

class GoogleDriveFolderRepository implements CloudFolderRepository {
  GoogleDriveFolderRepository(this._client, {required this.apiBaseUrl});

  final http.Client _client;
  final String apiBaseUrl;

  @override
  Future<List<CloudFolder>> listFolders({required String accessToken}) async {
    const query =
        "mimeType='application/vnd.google-apps.folder' and 'root' in parents and trashed=false";
    final uri = Uri.parse('$apiBaseUrl/files').replace(
      queryParameters: {
        'q': query,
        'fields': 'files(id,name)',
        'pageSize': '50',
        'orderBy': 'name',
      },
    );
    final response = await _client
        .get(uri, headers: _authorizationHeader(accessToken))
        .timeout(_requestTimeout, onTimeout: _listTimeout('Google Drive'));

    if (response.statusCode != 200) {
      _throwIfUnauthorized('Google Drive', response);
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final files = (data['files'] as List<dynamic>?) ?? const [];
    return files.map((entry) {
      final folder = entry as Map<String, dynamic>;
      return CloudFolder(
        id: folder['id'] as String,
        name: folder['name'] as String,
        path: folder['name'] as String,
      );
    }).toList();
  }

  @override
  Future<CloudFolder> createFolder({
    required String accessToken,
    required String name,
    CloudFolder? parent,
  }) async {
    final response = await _client
        .post(
          Uri.parse('$apiBaseUrl/files'),
          headers: _jsonAuthorizationHeader(accessToken),
          body: jsonEncode({
            'name': name,
            'mimeType': 'application/vnd.google-apps.folder',
            if (parent != null && parent.id.trim().isNotEmpty)
              'parents': [parent.id],
          }),
        )
        .timeout(_requestTimeout, onTimeout: _createTimeout('Google Drive'));

    if (response.statusCode != 200) {
      _throwIfUnauthorized('Google Drive', response);
      throw CloudFolderException(
        'Failed to create Google Drive folder (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final responseName = (data['name'] as String?) ?? name;
    return CloudFolder(
      id: data['id'] as String,
      name: responseName,
      path: CloudFolder.joinPath(parent?.path ?? '', responseName),
    );
  }
}

class OneDriveFolderRepository implements CloudFolderRepository {
  OneDriveFolderRepository(this._client, {required this.apiBaseUrl});

  final http.Client _client;
  final String apiBaseUrl;

  @override
  Future<List<CloudFolder>> listFolders({required String accessToken}) async {
    final uri = Uri.parse(
      '$apiBaseUrl/me/drive/root/children'
      '?\$filter=folder ne null&\$select=id,name&\$top=50&\$orderby=name',
    );
    final response = await _client
        .get(uri, headers: _authorizationHeader(accessToken))
        .timeout(_requestTimeout, onTimeout: _listTimeout('OneDrive'));

    if (response.statusCode != 200) {
      _throwIfUnauthorized('OneDrive', response);
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (data['value'] as List<dynamic>?) ?? const [];
    return items.map((entry) {
      final folder = entry as Map<String, dynamic>;
      return CloudFolder(
        id: folder['id'] as String,
        name: folder['name'] as String,
        path: folder['name'] as String,
      );
    }).toList();
  }

  @override
  Future<CloudFolder> createFolder({
    required String accessToken,
    required String name,
    CloudFolder? parent,
  }) async {
    final normalizedParentId = parent?.id.trim();
    final endpoint = normalizedParentId?.isNotEmpty == true
        ? '$apiBaseUrl/me/drive/items/$normalizedParentId/children'
        : '$apiBaseUrl/me/drive/root/children';
    final response = await _client
        .post(
          Uri.parse(endpoint),
          headers: _jsonAuthorizationHeader(accessToken),
          body: jsonEncode({
            'name': name,
            'folder': <String, dynamic>{},
            '@microsoft.graph.conflictBehavior': 'rename',
          }),
        )
        .timeout(_requestTimeout, onTimeout: _createTimeout('OneDrive'));

    if (response.statusCode != 200 && response.statusCode != 201) {
      _throwIfUnauthorized('OneDrive', response);
      throw CloudFolderException(
        'Failed to create OneDrive folder (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final responseName = (data['name'] as String?) ?? name;
    return CloudFolder(
      id: data['id'] as String,
      name: responseName,
      path: CloudFolder.joinPath(parent?.path ?? '', responseName),
    );
  }
}

class DropboxFolderRepository implements CloudFolderRepository {
  DropboxFolderRepository(this._client, {required this.apiBaseUrl});

  final http.Client _client;
  final String apiBaseUrl;

  @override
  Future<List<CloudFolder>> listFolders({required String accessToken}) async {
    final response = await _client
        .post(
          Uri.parse('$apiBaseUrl/files/list_folder'),
          headers: _jsonAuthorizationHeader(accessToken),
          body: jsonEncode({
            'path': '',
            'recursive': false,
            'include_deleted': false,
            'include_has_explicit_shared_members': false,
            'include_mounted_folders': true,
            'include_non_downloadable_files': true,
          }),
        )
        .timeout(_requestTimeout, onTimeout: _listTimeout('Dropbox'));

    if (response.statusCode != 200) {
      _throwIfUnauthorized('Dropbox', response);
      return [];
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final entries = (data['entries'] as List<dynamic>?) ?? const [];
    return entries
        .where((entry) => (entry as Map<String, dynamic>)['.tag'] == 'folder')
        .map((entry) {
          final folder = entry as Map<String, dynamic>;
          final name = (folder['name'] as String?)?.trim() ?? 'Untitled';
          final path = (folder['path_display'] as String?)?.trim();
          return CloudFolder(
            id: path?.isNotEmpty == true ? path! : '/$name',
            name: name,
            path: path?.isNotEmpty == true ? path! : '/$name',
          );
        })
        .toList()
      ..sort(
        (left, right) =>
            left.name.toLowerCase().compareTo(right.name.toLowerCase()),
      );
  }

  @override
  Future<CloudFolder> createFolder({
    required String accessToken,
    required String name,
    CloudFolder? parent,
  }) async {
    final joinedPath = CloudFolder.joinPath(parent?.path ?? '', name);
    final targetPath = joinedPath.startsWith('/') ? joinedPath : '/$joinedPath';
    final response = await _client
        .post(
          Uri.parse('$apiBaseUrl/files/create_folder_v2'),
          headers: _jsonAuthorizationHeader(accessToken),
          body: jsonEncode({'path': targetPath, 'autorename': false}),
        )
        .timeout(_requestTimeout, onTimeout: _createTimeout('Dropbox'));

    if (response.statusCode != 200) {
      _throwIfUnauthorized('Dropbox', response);
      throw CloudFolderException(
        'Failed to create Dropbox folder (${response.statusCode}): '
        '${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final metadata = (data['metadata'] as Map<String, dynamic>?) ?? const {};
    final path = (metadata['path_display'] as String?)?.trim();
    final responseName = (metadata['name'] as String?)?.trim();
    return CloudFolder(
      id: path?.isNotEmpty == true ? path! : targetPath,
      name: responseName?.isNotEmpty == true ? responseName! : name,
      path: path?.isNotEmpty == true ? path! : targetPath,
    );
  }
}

class CloudFolderException implements Exception {
  const CloudFolderException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _requestTimeout = Duration(seconds: 20);

Map<String, String> _authorizationHeader(String accessToken) => {
  'Authorization': 'Bearer $accessToken',
};

Map<String, String> _jsonAuthorizationHeader(String accessToken) => {
  ..._authorizationHeader(accessToken),
  'Content-Type': 'application/json',
};

void _throwIfUnauthorized(String provider, http.Response response) {
  if (response.statusCode == 401 || response.statusCode == 403) {
    throw OAuthApiException(
      '$provider rejected the access token (${response.statusCode}): '
      '${response.body}',
      authRejected: true,
    );
  }
}

Future<http.Response> Function() _listTimeout(String provider) =>
    () => throw TimeoutException(
      '$provider folder list timed out after 20 seconds',
    );

Future<http.Response> Function() _createTimeout(String provider) =>
    () => throw TimeoutException(
      '$provider folder creation timed out after 20 seconds',
    );

@Riverpod(keepAlive: true)
http.Client cloudFolderHttpClient(Ref ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
}

@Riverpod(keepAlive: true)
CloudFolderRepository cloudFolderRepository(Ref ref, String provider) {
  final client = ref.watch(cloudFolderHttpClientProvider);
  return switch (provider.trim().toLowerCase()) {
    'google' => GoogleDriveFolderRepository(
      client,
      apiBaseUrl: RuntimeConfig.googleDriveApiBase,
    ),
    'onedrive' => OneDriveFolderRepository(
      client,
      apiBaseUrl: RuntimeConfig.oneDriveApiBase,
    ),
    'dropbox' => DropboxFolderRepository(
      client,
      apiBaseUrl: RuntimeConfig.dropboxApiBase,
    ),
    _ => throw UnsupportedError(
      'Folder operations are not supported for provider: $provider',
    ),
  };
}
