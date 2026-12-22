// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_settings_writer.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Writes the settings of a saved backup from its stored row and policy.
/// Screens call it after each change to the backup, its folders or its rules.

@ProviderFor(backupSettingsWriter)
final backupSettingsWriterProvider = BackupSettingsWriterProvider._();

/// Writes the settings of a saved backup from its stored row and policy.
/// Screens call it after each change to the backup, its folders or its rules.

final class BackupSettingsWriterProvider
    extends
        $FunctionalProvider<
          BackupSettingsWriter,
          BackupSettingsWriter,
          BackupSettingsWriter
        >
    with $Provider<BackupSettingsWriter> {
  /// Writes the settings of a saved backup from its stored row and policy.
  /// Screens call it after each change to the backup, its folders or its rules.
  BackupSettingsWriterProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupSettingsWriterProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupSettingsWriterHash();

  @$internal
  @override
  $ProviderElement<BackupSettingsWriter> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  BackupSettingsWriter create(Ref ref) {
    return backupSettingsWriter(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BackupSettingsWriter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BackupSettingsWriter>(value),
    );
  }
}

String _$backupSettingsWriterHash() =>
    r'93094acf987ad3b473680ecabf9ce91b014cb8b9';
