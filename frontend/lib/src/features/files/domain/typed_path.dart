import 'folder_path.dart';

/// Location ID of [name] inside the folder with ID [parentId]. Names are
/// percent-encoded like the engine's own IDs, so `/` inside a name survives.
String childLocationId(String parentId, String name) {
  final base = parentId.replaceAll(RegExp(r'/+$'), '');
  return '$base/${Uri.encodeComponent(name)}';
}

/// [id] in the one spelling IDs are compared in. The engine writes a place's
/// top folder as `conn:abc`, the app opens it as `conn:abc/`, and the two
/// sides escape some characters differently.
String locationKey(String id) {
  final bare = id.replaceAll(RegExp(r'/+$'), '');
  try {
    return Uri.decodeComponent(bare);
  } on Object {
    // A name that is not valid percent-encoding is compared as it is.
    return bare;
  }
}

/// The [locationKey] of the folder that holds item [id], or null for a place.
String? parentLocationKey(String id) {
  final bare = id.replaceAll(RegExp(r'/+$'), '');
  final slash = bare.lastIndexOf('/');
  return slash < 0 ? null : locationKey(bare.substring(0, slash));
}

/// The item's own name in a Location ID, as a person reads it.
String locationName(String id) =>
    locationKey(id.replaceAll(RegExp(r'/+$'), '').split('/').last);

/// A local place and the absolute folder it stands for on this device.
class LocalPlaceRoot {
  const LocalPlaceRoot({required this.place, required this.folder});

  final FolderRef place;

  /// Absolute folder, with `/` separators and no trailing `/`.
  final String folder;
}

/// The folder a typed path names, inside the same place as [current]. Text
/// is read as segments separated by `/`: empty and `.` segments are skipped,
/// `..` goes up one folder but never above the place. Null for This device,
/// which has no place to type into.
FolderPath? typedFolderPath(FolderPath current, String text) {
  if (current.isThisDeviceRoot) return null;
  return _walk(FolderPath([current.place]), text.split('/'));
}

/// Like [typedFolderPath], but an absolute path (or one starting with `~/`,
/// read from [home]) that falls inside a local place opens in that place.
/// Any other absolute path is read as relative, so the folder is not found.
FolderPath? typedPathTo(
  FolderPath current,
  String text, {
  required List<LocalPlaceRoot> roots,
  String? home,
}) {
  if (current.isThisDeviceRoot) return null;
  var absolute = text.trim().replaceAll('\\', '/');
  if (home != null && (absolute == '~' || absolute.startsWith('~/'))) {
    absolute = home.replaceAll('\\', '/') + absolute.substring(1);
  }
  final isAbsolute =
      absolute.startsWith('/') || RegExp(r'^[A-Za-z]:/').hasMatch(absolute);
  if (!isAbsolute) return typedFolderPath(current, text);
  LocalPlaceRoot? best;
  for (final root in roots) {
    final folder = root.folder.replaceAll(RegExp(r'/+$'), '');
    final inside = absolute == folder || absolute.startsWith('$folder/');
    if (inside && (best == null || folder.length > best.folder.length)) {
      best = root;
    }
  }
  if (best == null) return typedFolderPath(current, text);
  final rest = absolute.substring(
    best.folder.replaceAll(RegExp(r'/+$'), '').length,
  );
  return _walk(FolderPath([best.place]), rest.split('/'));
}

FolderPath _walk(FolderPath start, Iterable<String> segments) {
  var path = start;
  for (final raw in segments) {
    final segment = raw.trim();
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (path.crumbs.length > 1) path = path.upTo(path.crumbs.length - 2);
      continue;
    }
    path = path.child(
      FolderRef(id: childLocationId(path.locationId, segment), title: segment),
    );
  }
  return path;
}

/// The text shown in the path field: the folders below the place, with `/`.
String typedPathText(FolderPath path) =>
    [for (final crumb in path.crumbs.skip(1)) crumb.title].join('/');
