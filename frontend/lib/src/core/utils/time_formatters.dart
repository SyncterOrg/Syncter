/// The short month names, in order.
const monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Friendly local timestamps used by rows and sidebars: `Today, 09:41`,
/// `Yesterday, 09:41`, `Dec 14, 09:41` in the current year, then
/// `2025-12-14 09:41`.
String formatFriendlyDateTime(DateTime value, {DateTime? now}) {
  final local = value.toLocal();
  final current = now ?? DateTime.now();
  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
  String two(int number) => number.toString().padLeft(2, '0');
  final time = '${two(local.hour)}:${two(local.minute)}';
  if (sameDay(local, current)) return 'Today, $time';
  if (sameDay(local, current.subtract(const Duration(days: 1)))) {
    return 'Yesterday, $time';
  }
  if (local.year == current.year) {
    return '${monthNames[local.month - 1]} ${local.day}, $time';
  }
  return '${local.year}-${two(local.month)}-${two(local.day)} $time';
}
