import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Redirects path_provider to a fresh system temp folder for the process.
Future<void> useTemporaryAppData() async {
  if (PathProviderPlatform.instance is _TemporaryPathProvider) return;
  final root = await Directory.systemTemp.createTemp(
    'syncter-integration-data-',
  );
  for (final name in const [
    'support',
    'documents',
    'tmp',
    'cache',
    'downloads',
    'library',
  ]) {
    await Directory('${root.path}/$name').create(recursive: true);
  }
  PathProviderPlatform.instance = _TemporaryPathProvider(root.path);
}

class _TemporaryPathProvider extends PathProviderPlatform {
  _TemporaryPathProvider(this.root);

  final String root;

  Future<String> _dir(String name) async {
    final directory = Directory('$root/$name');
    await directory.create(recursive: true);
    return directory.path;
  }

  @override
  Future<String?> getTemporaryPath() => _dir('tmp');

  @override
  Future<String?> getApplicationSupportPath() => _dir('support');

  @override
  Future<String?> getApplicationDocumentsPath() => _dir('documents');

  @override
  Future<String?> getApplicationCachePath() => _dir('cache');

  @override
  Future<String?> getDownloadsPath() => _dir('downloads');

  @override
  Future<String?> getLibraryPath() => _dir('library');
}
