import 'file_view.dart';
import 'folder_path.dart';
import 'typed_path.dart';

/// Recent folders are capped so the list stays short; the cap is a
/// placeholder until the designs set one.
const recentFoldersLimit = 10;

/// Files state kept in the app's preferences.
class FilesSavedState {
  const FilesSavedState({
    this.favourites = const [],
    this.recent = const [],
    this.workspace,
    this.folderNames = const {},
    this.placeViews = const {},
  });

  factory FilesSavedState.fromJson(Map<String, dynamic> json) {
    return FilesSavedState(
      favourites: [
        for (final entry in json['favourites'] as List? ?? const [])
          FolderPath.fromJson(Map<String, dynamic>.from(entry as Map)),
      ],
      recent: [
        for (final entry in json['recent'] as List? ?? const [])
          FolderPath.fromJson(Map<String, dynamic>.from(entry as Map)),
      ],
      workspace: json['workspace'] is Map
          ? FilesWorkspace.fromJson(
              Map<String, dynamic>.from(json['workspace'] as Map),
            )
          : null,
      folderNames: {
        for (final entry in (json['folder_names'] as Map? ?? const {}).entries)
          if (entry.value is String) '${entry.key}': entry.value as String,
      },
      placeViews: {
        for (final entry in (json['place_views'] as Map? ?? const {}).entries)
          if (entry.value is Map)
            '${entry.key}': FileViewOptions.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            ),
      },
    );
  }

  final List<FolderPath> favourites;
  final List<FolderPath> recent;
  final FilesWorkspace? workspace;

  /// Names of the folders added on this device, by Location ID. The engine
  /// sends only the ID.
  final Map<String, String> folderNames;

  /// View, sort and type filter of each place, by place Location ID. The name
  /// filter is not saved.
  final Map<String, FileViewOptions> placeViews;

  FilesSavedState copyWith({
    List<FolderPath>? favourites,
    List<FolderPath>? recent,
    FilesWorkspace? workspace,
    Map<String, String>? folderNames,
    Map<String, FileViewOptions>? placeViews,
  }) => FilesSavedState(
    favourites: favourites ?? this.favourites,
    recent: recent ?? this.recent,
    workspace: workspace ?? this.workspace,
    folderNames: folderNames ?? this.folderNames,
    placeViews: placeViews ?? this.placeViews,
  );

  /// The saved view of [placeId], or the default when none was saved.
  FileViewOptions viewFor(String placeId) =>
      placeViews[placeId] ?? const FileViewOptions();

  /// Compared by Location ID: a renamed place keeps its favourites.
  bool isFavourite(FolderPath path) =>
      favourites.any((entry) => _sameFolder(entry, path));

  static bool _sameFolder(FolderPath a, FolderPath b) =>
      locationKey(a.locationId) == locationKey(b.locationId);

  /// Pins [path] to Favourites, or unpins it when already pinned. New pins go
  /// last, so the list keeps the order the person made it in.
  FilesSavedState withFavouriteToggled(FolderPath path) {
    if (path.isThisDeviceRoot) return this;
    if (isFavourite(path)) {
      return copyWith(
        favourites: [
          for (final entry in favourites)
            if (!_sameFolder(entry, path)) entry,
        ],
      );
    }
    return copyWith(favourites: [...favourites, path]);
  }

  /// Without the place [placeId]: its name, its view, and the favourites and
  /// recent folders inside it.
  FilesSavedState withoutPlace(String placeId) => copyWith(
    favourites: [
      for (final entry in favourites)
        if (locationKey(entry.place.id) != locationKey(placeId)) entry,
    ],
    recent: [
      for (final entry in recent)
        if (locationKey(entry.place.id) != locationKey(placeId)) entry,
    ],
    folderNames: {...folderNames}..remove(placeId),
    placeViews: {...placeViews}..remove(placeId),
  );

  /// Most recent first, without repeats, capped at [recentFoldersLimit].
  FilesSavedState withRecent(FolderPath path) {
    if (path.locationId.isEmpty || path.locationId.startsWith('unavailable:')) {
      return this;
    }
    final next = [
      path,
      for (final entry in recent)
        if (entry != path) entry,
    ];
    return copyWith(recent: next.take(recentFoldersLimit).toList());
  }

  Map<String, dynamic> toJson() => {
    'favourites': [for (final entry in favourites) entry.toJson()],
    'recent': [for (final entry in recent) entry.toJson()],
    if (workspace != null) 'workspace': workspace!.toJson(),
    'folder_names': folderNames,
    'place_views': {
      for (final entry in placeViews.entries) entry.key: entry.value.toJson(),
    },
  };
}
