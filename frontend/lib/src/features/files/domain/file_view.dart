import 'location_models.dart';

/// How a folder's entries are drawn. Columns is desktop only; phones draw
/// it as a list.
enum FilesLayout { mosaic, list, gallery, columns }

enum FilesSort { nameAsc, nameDesc, newest, oldest, sizeAsc, sizeDesc }

enum FilesTypeFilter { all, photos, documents, audio, video, other }

String filesSortLabel(FilesSort sort) => switch (sort) {
  FilesSort.nameAsc => 'Name A-Z',
  FilesSort.nameDesc => 'Name Z-A',
  FilesSort.newest => 'Newest first',
  FilesSort.oldest => 'Oldest first',
  FilesSort.sizeAsc => 'Size small-large',
  FilesSort.sizeDesc => 'Size large-small',
};

String filesTypeLabel(FilesTypeFilter filter) => switch (filter) {
  FilesTypeFilter.all => 'All files',
  FilesTypeFilter.photos => 'Photos',
  FilesTypeFilter.documents => 'Documents',
  FilesTypeFilter.audio => 'Audio',
  FilesTypeFilter.video => 'Video',
  FilesTypeFilter.other => 'Other',
};

/// The pictures of the "Photos" filter; each gets a picture icon.
const photoExtensions = {
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'heic',
  'heif',
  'bmp',
  'tif',
  'tiff',
};
const _documentExts = {
  'pdf',
  'doc',
  'docx',
  'txt',
  'md',
  'rtf',
  'pages',
  'key',
  'ppt',
  'pptx',
  'xls',
  'xlsx',
  'csv',
  'json',
  'xml',
};
const _audioExts = {'mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a'};
const _videoExts = {'mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v'};

/// Lower-case extension of [name], or empty when it has none.
String fileExtensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Whether [entry] belongs to [filter]. Folders match only "All files".
bool matchesTypeFilter(FileEntry entry, FilesTypeFilter filter) {
  if (filter == FilesTypeFilter.all) return true;
  if (entry.isFolder) return false;
  return extensionMatches(fileExtensionOf(entry.name), filter);
}

/// Whether files with the extension [ext] belong to [filter].
bool extensionMatches(String ext, FilesTypeFilter filter) {
  return switch (filter) {
    FilesTypeFilter.all => true,
    FilesTypeFilter.photos => photoExtensions.contains(ext),
    FilesTypeFilter.documents => _documentExts.contains(ext),
    FilesTypeFilter.audio => _audioExts.contains(ext),
    FilesTypeFilter.video => _videoExts.contains(ext),
    FilesTypeFilter.other =>
      !photoExtensions.contains(ext) &&
          !_documentExts.contains(ext) &&
          !_audioExts.contains(ext) &&
          !_videoExts.contains(ext),
  };
}

/// The last result of [visibleEntries]. A tap or a repaint with the same list
/// must not sort a folder of 100,000 items again.
class VisibleEntriesCache {
  List<FileEntry>? _items;
  (FilesSort, FilesTypeFilter, String)? _by;
  List<FileEntry> _visible = const [];

  List<FileEntry> of(
    List<FileEntry> items, {
    required FilesSort sort,
    required FilesTypeFilter type,
    String nameQuery = '',
  }) {
    final by = (sort, type, nameQuery);
    if (!identical(items, _items) || by != _by) {
      _items = items;
      _by = by;
      _visible = visibleEntries(
        items,
        sort: sort,
        type: type,
        nameQuery: nameQuery,
      );
    }
    return _visible;
  }
}

/// Filters by type and by a name typed in "Filter this folder…", then sorts.
/// The name match ignores case; an empty [nameQuery] matches everything.
List<FileEntry> visibleEntries(
  List<FileEntry> items, {
  required FilesSort sort,
  required FilesTypeFilter type,
  String nameQuery = '',
}) {
  final query = nameQuery.trim().toLowerCase();
  // Each name is lower-cased once, not in every comparison.
  final kept = <({FileEntry entry, String name})>[];
  for (final entry in items) {
    if (!matchesTypeFilter(entry, type)) continue;
    final name = entry.name.toLowerCase();
    if (query.isEmpty || name.contains(query)) {
      kept.add((entry: entry, name: name));
    }
  }
  final unknown = DateTime(1970);
  int byDate(FileEntry a, FileEntry b) =>
      (a.modified ?? unknown).compareTo(b.modified ?? unknown);
  kept.sort(switch (sort) {
    FilesSort.nameAsc => (a, b) => a.name.compareTo(b.name),
    FilesSort.nameDesc => (a, b) => b.name.compareTo(a.name),
    FilesSort.newest => (a, b) => byDate(b.entry, a.entry),
    FilesSort.oldest => (a, b) => byDate(a.entry, b.entry),
    FilesSort.sizeAsc => (a, b) => a.entry.size.compareTo(b.entry.size),
    FilesSort.sizeDesc => (a, b) => b.entry.size.compareTo(a.entry.size),
  });
  return [for (final item in kept) item.entry];
}

/// What a drop does: the same place moves, another place copies. Alt/Option
/// forces copy everywhere; Cmd or Shift forces move. Ctrl forces copy on
/// Windows and Linux, as Explorer and Linux file managers do.
enum DropEffect { copy, move }

DropEffect resolveDropEffect({
  required bool samePlace,
  required bool altPressed,
  required bool moveModifierPressed,
  bool controlForcesCopy = false,
  bool controlPressed = false,
}) {
  if (altPressed) return DropEffect.copy;
  if (controlForcesCopy && controlPressed) return DropEffect.copy;
  if (moveModifierPressed) return DropEffect.move;
  return samePlace ? DropEffect.move : DropEffect.copy;
}

/// The view, sort and type filter the person picked. Shared by every pane.
class FileViewOptions {
  const FileViewOptions({
    this.layout = FilesLayout.list,
    this.sort = FilesSort.nameAsc,
    this.type = FilesTypeFilter.all,
  });

  final FilesLayout layout;
  final FilesSort sort;
  final FilesTypeFilter type;

  factory FileViewOptions.fromJson(Map<String, dynamic> json) {
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) {
      for (final value in values) {
        if (value.name == name) return value;
      }
      return fallback;
    }

    const defaults = FileViewOptions();
    return FileViewOptions(
      layout: pick(FilesLayout.values, json['layout'], defaults.layout),
      sort: pick(FilesSort.values, json['sort'], defaults.sort),
      type: pick(FilesTypeFilter.values, json['type'], defaults.type),
    );
  }

  Map<String, dynamic> toJson() => {
    'layout': layout.name,
    'sort': sort.name,
    'type': type.name,
  };

  FileViewOptions copyWith({
    FilesLayout? layout,
    FilesSort? sort,
    FilesTypeFilter? type,
  }) => FileViewOptions(
    layout: layout ?? this.layout,
    sort: sort ?? this.sort,
    type: type ?? this.type,
  );
}
