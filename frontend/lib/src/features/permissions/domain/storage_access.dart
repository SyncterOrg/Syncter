/// Whether Android lets the app read the phone's shared storage.
///
/// Other platforms have no runtime file-access gate, so they report
/// [notNeeded].
enum StorageAccessState { granted, denied, permanentlyDenied, notNeeded }

/// Immutable storage-access state for the current platform.
class StorageAccessStatus {
  const StorageAccessStatus({
    required this.state,
    this.usesAllFilesSettings = false,
    this.apiLevel,
  });

  const StorageAccessStatus.granted({
    bool usesAllFilesSettings = false,
    int? apiLevel,
  }) : this(
         state: StorageAccessState.granted,
         usesAllFilesSettings: usesAllFilesSettings,
         apiLevel: apiLevel,
       );

  const StorageAccessStatus.denied({
    bool usesAllFilesSettings = false,
    int? apiLevel,
  }) : this(
         state: StorageAccessState.denied,
         usesAllFilesSettings: usesAllFilesSettings,
         apiLevel: apiLevel,
       );

  const StorageAccessStatus.permanentlyDenied({
    bool usesAllFilesSettings = false,
    int? apiLevel,
  }) : this(
         state: StorageAccessState.permanentlyDenied,
         usesAllFilesSettings: usesAllFilesSettings,
         apiLevel: apiLevel,
       );

  const StorageAccessStatus.notNeeded()
    : this(state: StorageAccessState.notNeeded);

  final StorageAccessState state;

  /// True when the grant lives in Android's "All files access" page
  /// (Android 11+). False means the runtime permission dialog (Android 10-).
  final bool usesAllFilesSettings;

  /// Android API level when known.
  final int? apiLevel;

  bool get isAllowed =>
      state == StorageAccessState.granted ||
      state == StorageAccessState.notNeeded;

  bool get isNeedsAccess =>
      state == StorageAccessState.denied ||
      state == StorageAccessState.permanentlyDenied;

  bool get isPermanentlyDenied => state == StorageAccessState.permanentlyDenied;

  bool get isDenied => state == StorageAccessState.denied;

  /// The label for the Android folder-protection notice.
  static const protectedFolderTitle = "This folder can't be backed up";

  static String protectedFolderMessage(String folder) =>
      'Android does not let apps read “$folder”. Choose another folder.';

  @override
  bool operator ==(Object other) =>
      other is StorageAccessStatus &&
      other.state == state &&
      other.usesAllFilesSettings == usesAllFilesSettings &&
      other.apiLevel == apiLevel;

  @override
  int get hashCode => Object.hash(state, usesAllFilesSettings, apiLevel);

  @override
  String toString() => 'StorageAccessStatus($state)';
}
