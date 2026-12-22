/// Byte count as the designs write it: "84 KB", "2.1 MB", "480 MB".
String formatFileSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  if (bytes < 1000) return '$bytes B';
  var value = bytes / 1000;
  var unit = 1;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final text = value >= 10
      ? value.round().toString()
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

const _months = [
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

/// "Today", "Yesterday", "12 Dec", or "12 Dec 2025" from another year.
String formatEntryDate(DateTime? date, {required DateTime now}) {
  if (date == null) return '';
  final today = now;
  final day = DateTime(date.year, date.month, date.day);
  final todayDay = DateTime(today.year, today.month, today.day);
  final days = todayDay.difference(day).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  final short = '${date.day} ${_months[date.month - 1]}';
  return date.year == today.year ? short : '$short ${date.year}';
}

/// Breadcrumb subtitle under a pushed folder: "Work S3 · projects".
String? folderSubtitle(List<String> crumbTitles) {
  if (crumbTitles.length < 2) return null;
  final parts = [
    crumbTitles.first,
    if (crumbTitles.length > 2) crumbTitles[crumbTitles.length - 2],
  ];
  return parts.join(' · ');
}
