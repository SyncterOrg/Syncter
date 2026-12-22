import 'package:flutter/foundation.dart';

@immutable
class StaticConnectionConfig {
  const StaticConnectionConfig({
    required this.provider,
    this.host = '',
    this.port = '',
    this.username = '',
    this.password = '',
    this.domain = '',
    this.url = '',
    this.webdavVendor = 'other',
    this.s3Provider = 'Other',
    this.region = '',
    this.accessKey = '',
    this.secretKey = '',
    this.account = '',
    this.key = '',
    this.sftpKeyFile = '',
    this.sftpKeyPassphrase = '',
  });

  final String provider;
  final String host;
  final String port;
  final String username;
  final String password;
  final String domain;
  final String url;
  final String webdavVendor;
  final String s3Provider;
  final String region;
  final String accessKey;
  final String secretKey;
  final String account;
  final String key;
  final String sftpKeyFile;
  final String sftpKeyPassphrase;

  Map<String, String> toRcloneConfig() {
    final normalizedProvider = provider.trim().toLowerCase();
    return switch (normalizedProvider) {
      's3' => _s3Config(),
      'cloudflare' => _r2Config(),
      'b2' => _b2Config(),
      'sftp' => _sftpConfig(),
      'smb' => _smbConfig(),
      'webdav' => _webdavConfig(),
      _ => throw FormatException(
        'Unsupported static storage provider: $provider',
      ),
    };
  }

  String get displayName {
    final normalizedProvider = provider.trim().toLowerCase();
    return switch (normalizedProvider) {
      's3' => 'S3 — ${_endpointLabel(url)}',
      'b2' => 'Backblaze B2',
      'cloudflare' => 'Cloudflare R2',
      'sftp' => 'SFTP — ${host.trim()}',
      'smb' => 'SMB — ${host.trim()}',
      'webdav' => 'WebDAV — ${_endpointLabel(url)}',
      _ => provider.trim(),
    };
  }

  Map<String, String> _s3Config() {
    _require(accessKey, 'Access key is required for S3');
    _require(secretKey, 'Secret key is required for S3');
    final normalizedS3Provider = s3Provider.trim().isEmpty
        ? 'Other'
        : s3Provider.trim();
    final endpoint = url.trim();
    if (normalizedS3Provider != 'AWS') {
      _require(endpoint, 'Endpoint URL is required for S3-compatible storage');
      _requireHttpUrl(endpoint, 'S3 endpoint');
    } else if (endpoint.isNotEmpty) {
      _requireHttpUrl(endpoint, 'S3 endpoint');
    }

    return {
      'type': 's3',
      'provider': normalizedS3Provider,
      'access_key_id': accessKey.trim(),
      'secret_access_key': secretKey,
      if (endpoint.isNotEmpty) 'endpoint': _withoutTrailingSlash(endpoint),
      if (region.trim().isNotEmpty) 'region': region.trim(),
      if (endpoint.isNotEmpty) 'force_path_style': 'true',
    };
  }

  Map<String, String> _r2Config() {
    _require(url, 'Account endpoint is required for Cloudflare R2');
    _requireHttpUrl(url.trim(), 'Account endpoint');
    _require(accessKey, 'Access key is required for Cloudflare R2');
    _require(secretKey, 'Secret key is required for Cloudflare R2');
    return {
      'type': 's3',
      'provider': 'Cloudflare',
      'access_key_id': accessKey.trim(),
      'secret_access_key': secretKey.trim(),
      // A bucket's own page shows the endpoint with the bucket name behind it.
      'endpoint': Uri.parse(url.trim()).origin,
      'region': 'auto',
      // R2 keys made for one bucket may not look for or create buckets.
      'no_check_bucket': 'true',
    };
  }

  Map<String, String> _b2Config() {
    _require(account, 'Application key ID is required for Backblaze B2');
    _require(key, 'Application key is required for Backblaze B2');
    return {'type': 'b2', 'account': account.trim(), 'key': key};
  }

  Map<String, String> _sftpConfig() {
    _require(host, 'Host is required for SFTP');
    _require(username, 'Username is required for SFTP');
    final normalizedPort = _validPort(port, fallback: 22);
    final normalizedKeyFile = sftpKeyFile.trim();
    if (password.isEmpty && normalizedKeyFile.isEmpty) {
      throw const FormatException(
        'A password or private key file is required for SFTP',
      );
    }

    return {
      'type': 'sftp',
      'host': host.trim(),
      'user': username.trim(),
      'port': '$normalizedPort',
      if (password.isNotEmpty) 'pass': password,
      if (normalizedKeyFile.isNotEmpty) 'key_file': normalizedKeyFile,
      if (normalizedKeyFile.isNotEmpty && sftpKeyPassphrase.isNotEmpty)
        'key_file_pass': sftpKeyPassphrase,
      'shell_type': 'none',
      'disable_hashcheck': 'true',
    };
  }

  Map<String, String> _smbConfig() {
    _require(host, 'Host is required for SMB');
    _require(username, 'Username is required for SMB');
    _require(password, 'Password is required for SMB');
    return {
      'type': 'smb',
      'host': host.trim(),
      'user': username.trim(),
      'port': '${_validPort(port, fallback: 445)}',
      'pass': password,
      if (domain.trim().isNotEmpty) 'domain': domain.trim(),
    };
  }

  Map<String, String> _webdavConfig() {
    _require(url, 'URL is required for WebDAV');
    _requireHttpUrl(url.trim(), 'WebDAV URL');
    if (username.trim().isEmpty != password.isEmpty) {
      throw const FormatException(
        'WebDAV username and password must be supplied together',
      );
    }
    return {
      'type': 'webdav',
      'url': _ensureTrailingSlash(url.trim()),
      'vendor': webdavVendor.trim().isEmpty ? 'other' : webdavVendor.trim(),
      if (username.trim().isNotEmpty) 'user': username.trim(),
      if (password.isNotEmpty) 'pass': password,
    };
  }

  static void _require(String value, String message) {
    if (value.trim().isEmpty) throw FormatException(message);
  }

  static void _requireHttpUrl(String value, String label) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw FormatException('$label must be a valid HTTP or HTTPS URL');
    }
  }

  static int _validPort(String raw, {required int fallback}) {
    final normalized = raw.trim();
    final port = normalized.isEmpty ? fallback : int.tryParse(normalized);
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('Port must be between 1 and 65535');
    }
    return port;
  }

  static String _withoutTrailingSlash(String value) =>
      value.endsWith('/') ? value.substring(0, value.length - 1) : value;

  static String _ensureTrailingSlash(String value) =>
      value.endsWith('/') ? value : '$value/';

  static String _endpointLabel(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri?.host.isNotEmpty == true) return uri!.host;
    return raw.trim().isEmpty ? 'custom endpoint' : raw.trim();
  }
}
