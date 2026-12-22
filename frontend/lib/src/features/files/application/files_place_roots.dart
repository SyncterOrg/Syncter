import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/folder_path.dart';
import '../domain/places.dart';
import '../domain/typed_path.dart';
import 'files_preferences.dart';
import 'files_providers.dart';

part 'files_place_roots.g.dart';

/// Absolute folder of each local place on this device, as the engine reports
/// it in `LocationsList` (so places added before the field existed work too).
@riverpod
Future<List<LocalPlaceRoot>> localPlaceRoots(Ref ref) async {
  final locations = await ref.watch(locationsServiceProvider).list();
  final saved = await ref.watch(filesPreferencesProvider.future);
  final roots = <LocalPlaceRoot>[];
  for (final location in locations) {
    final folder = location.root;
    if (location.kind != 'local' || folder == null || folder.isEmpty) continue;
    final head = location.id.substring('local:'.length);
    roots.add(
      LocalPlaceRoot(
        place: FolderRef(
          id: location.id,
          title: saved.folderNames[location.id] ?? localPlaceTitle(head),
        ),
        folder: folder.replaceAll('\\', '/'),
      ),
    );
  }
  return roots;
}
