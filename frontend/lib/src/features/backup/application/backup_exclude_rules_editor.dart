import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ignore/exclude_rules.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/backup_settings_writer.dart';

part 'backup_exclude_rules_editor.g.dart';

/// Writes Never back up edits straight to the repository row, as Backup
/// settings do.
@riverpod
BackupExcludeRulesEditor backupExcludeRulesEditor(Ref ref) {
  return BackupExcludeRulesEditor(
    ref.watch(repositoryConfigServiceProvider),
    ref.watch(backupSettingsWriterProvider),
  );
}

class BackupExcludeRulesEditor {
  BackupExcludeRulesEditor(this._repositories, this._settings);

  final RepositoryConfigService _repositories;
  final BackupSettingsWriter _settings;

  /// Adds [paths] as `kind: "path"` entries, saving at once. This is the
  /// skipped-files sheet's "Always skip these files".
  Future<ExcludeRulesEdit> skipPaths(
    RepositoryConfig backup,
    Iterable<String> paths,
  ) async {
    final edit = (await _latest(backup)).addSkippedPaths(paths);
    if (edit.rules != edit.previous) {
      await _repositories.saveExcludeRules(backup.id, edit.rules);
      await _settings.writeSaved(backup.id);
    }
    return edit;
  }

  /// Undo of a removal, on the rules as they are saved now.
  Future<void> putBack(
    RepositoryConfig backup,
    ExcludeRulesRemoval removal,
  ) async => save(backup, (await _latest(backup)).undo(removal));

  Future<ExcludeRules> _latest(RepositoryConfig backup) async {
    try {
      return (await _repositories.getRepository(backup.id) ?? backup)
          .excludeRules;
    } on Object {
      return backup.excludeRules;
    }
  }

  /// Saves the rules after an edit.
  Future<void> save(RepositoryConfig backup, ExcludeRules rules) async {
    await _repositories.saveExcludeRules(backup.id, rules);
    await _settings.writeSaved(backup.id);
  }
}
