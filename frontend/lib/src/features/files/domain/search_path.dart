import 'folder_path.dart';
import 'location_models.dart';

/// The folder path that opens [hit] in Files: its place, then each folder
/// down to it. A folder hit opens itself; a file hit opens the folder it sits
/// in.
///
/// The hit's [SearchHit.path] is the item's path from the place root, name
/// included, the same as a listing's path. Folder IDs are cut from the hit's
/// own Location ID, so the segments keep their encoding.
FolderPath searchHitPath(SearchHit hit, {required String placeTitle}) {
  final ids = hit.id.split('/');
  final rootSegments = hit.place.startsWith('snap:') ? 2 : 1;
  final names = [
    for (final name in hit.path.split('/'))
      if (name.isNotEmpty) name,
  ];
  final folderCount = hit.isFolder ? names.length : names.length - 1;
  return FolderPath([
    FolderRef(id: '${ids.take(rootSegments).join('/')}/', title: placeTitle),
    for (var depth = 1; depth <= folderCount; depth++)
      FolderRef(
        id: ids.take(rootSegments + depth).join('/'),
        title: names[depth - 1],
      ),
  ]);
}
