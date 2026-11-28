import 'package:path/path.dart' as p;

import 'user_home.dart';

/// Folder paths as people know them, not as the sandbox spells them.
///
/// iOS file-picker paths look like
/// `/…/AppGroup/<uuid>/File Provider Storage/Photos` and Android ones like
/// `/storage/emulated/0/DCIM`; both are shown as the place the system's own
/// Files app names. On desktops the home folder becomes `~`.
String friendlyFolderPath(String path, {String? home}) {
  final raw = path.trim();
  if (raw.isEmpty) return raw;
  final normalized = raw.replaceAll('\\', '/');

  for (final (marker, label) in _sandboxRoots) {
    final i = normalized.indexOf(marker);
    if (i < 0) continue;
    final rest = normalized.substring(i + marker.length);
    return rest.isEmpty || rest == '/' ? label : '$label$rest';
  }

  final appDocuments = _appDocuments.firstMatch(normalized);
  if (appDocuments != null) {
    final rest = normalized.substring(appDocuments.end);
    return rest.isEmpty || rest == '/' ? 'Syncter' : 'Syncter$rest';
  }

  final userHome = (home ?? userHomeDirectory())?.replaceAll('\\', '/');
  if (userHome != null && userHome.length > 1) {
    final base = userHome.endsWith('/')
        ? userHome.substring(0, userHome.length - 1)
        : userHome;
    if (normalized == base) return '~';
    if (normalized.startsWith('$base/')) {
      return '~${normalized.substring(base.length)}';
    }
  }
  return raw;
}

/// The last part of [friendlyFolderPath]: "On My iPhone", "Photos", "~".
String friendlyFolderName(String path, {String? home}) {
  final friendly = friendlyFolderPath(path, home: home);
  if (friendly == '~' || !friendly.contains('/')) return friendly;
  final name = p.posix.basename(friendly);
  return name.isEmpty ? friendly : name;
}

const _sandboxRoots = [
  ('/File Provider Storage', 'On My iPhone'),
  ('/Mobile Documents/com~apple~CloudDocs', 'iCloud Drive'),
  ('/storage/emulated/0', 'Internal storage'),
];

// The app's own Documents folder inside its iOS/Android container.
final _appDocuments = RegExp(
  r'/(?:Containers/Data/Application/[0-9A-Fa-f-]{36}|data/user/0/[^/]+)/'
  r'(?:Documents|app_flutter)',
);
