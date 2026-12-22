import 'location_models.dart';

/// An entry being dragged between panes and tabs on desktop.
class DraggedEntry {
  const DraggedEntry({
    required this.entry,
    required this.placeTitle,
    required this.placeId,
    required this.folderId,
  });

  final FileEntry entry;

  /// Name of the place the entry comes from, for the clash prompt.
  final String placeTitle;

  /// Location ID of the place root; equal IDs mean the same place.
  final String placeId;

  /// Location ID of the folder the entry sits in.
  final String folderId;
}
