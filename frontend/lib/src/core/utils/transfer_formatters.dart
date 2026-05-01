abstract final class TransferFormatters {
  static String formatBytes(num bytes) {
    var value = bytes.toDouble();
    if (value.isNaN || value.isInfinite || value < 0) {
      value = 0;
    }

    const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }

    if (unitIndex == 0) {
      return '${value.toStringAsFixed(0)} ${units[unitIndex]}';
    }

    final decimals = value < 10 ? 1 : 0;
    return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
  }

  static String formatRate(num bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 B/s';
    return '${formatBytes(bytesPerSecond)}/s';
  }

  static String formatDurationSeconds(int seconds) {
    if (seconds <= 0) return '0s';
    final duration = Duration(seconds: seconds);
    if (duration.inHours > 0) {
      return '${duration.inHours}h ${duration.inMinutes.remainder(60)}m';
    }
    if (duration.inMinutes > 0) {
      return '${duration.inMinutes}m ${duration.inSeconds.remainder(60)}s';
    }
    return '${duration.inSeconds}s';
  }

  static String formatPercent(double fraction) {
    final percent = (fraction * 100).clamp(0, 100).round();
    return '$percent%';
  }
}
