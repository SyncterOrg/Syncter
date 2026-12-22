/// Selected entry IDs in one folder, with the anchor for Shift ranges.
class FileSelection {
  const FileSelection({this.ids = const {}, this.anchor, String? cursor})
    : cursor = cursor ?? anchor;

  final Set<String> ids;

  /// Where a Shift range starts.
  final String? anchor;

  /// Where the last Shift range ended. Arrow keys go on from here.
  final String? cursor;

  bool get isActive => ids.isNotEmpty;

  bool contains(String id) => ids.contains(id);

  FileSelection toggle(String id) {
    final next = {...ids};
    if (!next.remove(id)) next.add(id);
    return FileSelection(ids: next, anchor: id);
  }

  /// Selects the entries between the anchor and [id] in [visibleIds], in place
  /// of the range before it, so a range can shrink again. With no anchor in
  /// view, behaves like [toggle].
  FileSelection extendTo(String id, List<String> visibleIds) {
    final from = anchor == null ? -1 : visibleIds.indexOf(anchor!);
    Set<String> rangeTo(String? end) {
      final to = end == null ? -1 : visibleIds.indexOf(end);
      if (from < 0 || to < 0) return const {};
      return (from < to
              ? visibleIds.getRange(from, to + 1)
              : visibleIds.getRange(to, from + 1))
          .toSet();
    }

    final range = rangeTo(id);
    if (range.isEmpty) return toggle(id);
    return FileSelection(
      ids: ids.difference(rangeTo(cursor)).union(range),
      anchor: anchor,
      cursor: id,
    );
  }

  FileSelection clear() => const FileSelection();
}
