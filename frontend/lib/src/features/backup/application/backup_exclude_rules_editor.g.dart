// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'backup_exclude_rules_editor.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Writes Never back up edits straight to the repository row, as Backup
/// settings do.

@ProviderFor(backupExcludeRulesEditor)
final backupExcludeRulesEditorProvider = BackupExcludeRulesEditorProvider._();

/// Writes Never back up edits straight to the repository row, as Backup
/// settings do.

final class BackupExcludeRulesEditorProvider
    extends
        $FunctionalProvider<
          BackupExcludeRulesEditor,
          BackupExcludeRulesEditor,
          BackupExcludeRulesEditor
        >
    with $Provider<BackupExcludeRulesEditor> {
  /// Writes Never back up edits straight to the repository row, as Backup
  /// settings do.
  BackupExcludeRulesEditorProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupExcludeRulesEditorProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupExcludeRulesEditorHash();

  @$internal
  @override
  $ProviderElement<BackupExcludeRulesEditor> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  BackupExcludeRulesEditor create(Ref ref) {
    return backupExcludeRulesEditor(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BackupExcludeRulesEditor value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BackupExcludeRulesEditor>(value),
    );
  }
}

String _$backupExcludeRulesEditorHash() =>
    r'e8bd5307763e9732d4d82ab02a36d0aa8c72696d';
