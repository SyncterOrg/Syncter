/// The drive name until the person renames it. Matches the engine's default.
const defaultDriveName = 'Syncter';

/// State of the desktop drive, as the engine reports it. Holds no password.
class DriveStatus {
  const DriveStatus({
    required this.enabled,
    required this.serving,
    required this.waiting,
    required this.port,
    required this.portChanged,
    this.name = defaultDriveName,
    this.address,
    this.lastError,
    this.unreadableCount = 0,
  });

  const DriveStatus.off()
    : enabled = false,
      serving = false,
      waiting = false,
      port = 0,
      portChanged = false,
      name = defaultDriveName,
      address = null,
      lastError = null,
      unreadableCount = 0;

  factory DriveStatus.fromJson(Map<String, dynamic> json) {
    return DriveStatus(
      enabled: json['enabled'] as bool? ?? false,
      serving: json['serving'] as bool? ?? false,
      waiting: json['waiting'] as bool? ?? false,
      port: (json['port'] as num?)?.toInt() ?? 0,
      portChanged: json['port_changed'] as bool? ?? false,
      name: json['name'] as String? ?? defaultDriveName,
      address: json['address'] as String?,
      lastError: json['last_error'] as String?,
      unreadableCount: (json['unreadable_count'] as num?)?.toInt() ?? 0,
    );
  }

  final bool enabled;
  final bool serving;
  final bool waiting;
  final int port;
  final bool portChanged;

  /// The name Finder or Explorer shows for the drive.
  final String name;

  /// Plain loopback address. Never carries the password.
  final String? address;
  final String? lastError;

  /// Backup versions the drive leaves out because they cannot be read, in the
  /// backups opened so far.
  final int unreadableCount;
}

/// Result of `DriveMount`. [address] carries the password only when
/// [addressHasSecret] is true (Linux desktops other than GNOME and KDE).
class DriveMountResult {
  const DriveMountResult({
    required this.method,
    required this.address,
    required this.addressHasSecret,
    this.driveLetter,
  });

  factory DriveMountResult.fromJson(Map<String, dynamic> json) {
    return DriveMountResult(
      method: json['method'] as String? ?? '',
      address: json['address'] as String? ?? '',
      addressHasSecret: json['address_has_secret'] as bool? ?? false,
      driveLetter: json['drive_letter'] as String?,
    );
  }

  final String method;
  final String address;
  final bool addressHasSecret;
  final String? driveLetter;
}

/// Windows WebClient file size limit. [fixed] is true at the 4 GB limit.
class DriveWindowsLimit {
  const DriveWindowsLimit({required this.limitBytes, required this.fixed});

  factory DriveWindowsLimit.fromJson(Map<String, dynamic> json) {
    return DriveWindowsLimit(
      limitBytes: (json['limit_bytes'] as num?)?.toInt() ?? 0,
      fixed: json['fixed'] as bool? ?? false,
    );
  }

  final int limitBytes;
  final bool fixed;
}

/// Outcome of `DriveWindowsLimitFix`. Anything but [done] leaves the limit
/// unchanged.
enum DriveFixResult {
  done,
  cancelled,
  failed;

  static DriveFixResult parse(String? value) {
    return switch (value) {
      'done' => DriveFixResult.done,
      'cancelled' => DriveFixResult.cancelled,
      _ => DriveFixResult.failed,
    };
  }
}

/// A drive export returned `success: false`. [code] is the engine error code.
class DriveException implements Exception {
  const DriveException(this.code);

  final String code;

  @override
  String toString() => 'DriveException($code)';
}

/// Short app-style message for an engine error code.
String driveErrorMessage(String code) {
  return switch (code) {
    'DRIVE_OFF' => "Couldn't open the drive. Turn it on first.",
    'DRIVE_NOT_SERVING' =>
      "Couldn't open the drive. Syncter isn't serving it right now.",
    'SECRET_UNAVAILABLE' =>
      "Couldn't read the drive's password from secure storage.",
    'PORT_UNAVAILABLE' => "Couldn't find a free port for the drive.",
    'MOUNT_FAILED' => "Couldn't add the drive to this computer.",
    'MOUNT_UNSUPPORTED' => "This computer can't add the drive automatically. Copy the address instead.",
    'STORE_ERROR' => "Couldn't save the drive settings. Try again.",
    'TRASH_FAILED' => "Couldn't move the file to the Trash.",
    'DRIVE_NAME_LENGTH' => 'Use 1 to 64 characters for the drive name.',
    'DRIVE_NAME_CHARACTER' =>
      "The drive name can't use that character. Try a different name.",
    'DRIVE_NAME_EDGE' =>
      "The drive name can't start or end with a space or a dot.",
    'DRIVE_NAME_RESERVED' =>
      "That name is used by one of the drive's folders. Try a different name.",
    _ => "Couldn't update the drive. Try again.",
  };
}
