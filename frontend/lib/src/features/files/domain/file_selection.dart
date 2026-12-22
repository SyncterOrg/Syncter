/// Selected entry IDs in one folder, with the anchor for Shift-click ranges.
class FileSelection {
  const FileSelection({this.ids = const {}, this.anchor});

  final Set<String> ids;
  final String? anchor;

  bool get isActive => ids.isNotEmpty;

  bool contains(String id) => ids.contains(id);

  FileSelection toggle(String id) {
    final next = {...ids};
    if (!next.remove(id)) next.add(id);
    return FileSelection(ids: next, anchor: id);
  }

  /// Selects the entries between the anchor and [id] in [visibleIds]. With no
  /// anchor in view, behaves like [toggle].
  FileSelection extendTo(String id, List<String> visibleIds) {
    final from = anchor == null ? -1 : visibleIds.indexOf(anchor!);
    final to = visibleIds.indexOf(id);
    if (from < 0 || to < 0) return toggle(id);
    final lo = from < to ? from : to;
    final hi = from < to ? to : from;
    return FileSelection(
      ids: {...ids, ...visibleIds.sublist(lo, hi + 1)},
      anchor: anchor,
    );
  }

  FileSelection clear() => const FileSelection();
}
