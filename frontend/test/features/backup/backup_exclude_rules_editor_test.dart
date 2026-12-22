import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';
import 'package:syncter/src/features/backup/application/backup_exclude_rules_editor.dart';
import 'package:syncter/src/features/backup/data/backup_settings_writer.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';

class _RecordingRepositories implements RepositoryConfigService {
  _RecordingRepositories({this.current});

  /// The row as it is now, so a caller can pass a stale object.
  RepositoryConfig? current;

  final saved = <({String id, ExcludeRules rules})>[];

  @override
  Future<RepositoryConfig?> getRepository(String id) async {
    final latest = current;
    return latest != null && latest.id == id ? latest : null;
  }

  @override
  Future<void> saveExcludeRules(String repositoryId, ExcludeRules rules) async {
    saved.add((id: repositoryId, rules: rules));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoSettings extends Fake implements BackupSettingsWriter {
  @override
  Future<void> writeSaved(String backupId) async {}
}

void main() {
  test('Always skip adds the skipped paths and saves at once', () async {
    final repositories = _RecordingRepositories();
    final editor = BackupExcludeRulesEditor(repositories, _NoSettings());
    const backup = RepositoryConfig(
      id: 'repo-1',
      name: 'Documents',
      path: '/repo',
      excludeRules: ExcludeRules(
        entries: [ExcludeEntry.pattern('*.tmp')],
        followGitignore: true,
        followStignore: false,
      ),
    );

    final edit = await editor.skipPaths(backup, [
      '/data/locked',
      '/data/locked',
    ]);

    expect(edit.previous, backup.excludeRules);
    expect(edit.rules.entries.map((entry) => entry.value), [
      '*.tmp',
      '/data/locked',
    ]);
    expect(edit.rules.entries.last.kind, ExcludeEntryKind.path);
    expect(edit.rules.followGitignore, isTrue);
    expect(edit.rules.followStignore, isFalse);
    expect(repositories.saved.single.id, 'repo-1');
    expect(repositories.saved.single.rules, edit.rules);
  });

  test(
    'Always skip appends to the saved rules, not the stale object',
    () async {
      const stale = RepositoryConfig(
        id: 'repo-1',
        name: 'Documents',
        path: '/repo',
        excludeRules: ExcludeRules(entries: [ExcludeEntry.pattern('*.tmp')]),
      );
      final current = stale.copyWith(
        excludeRules: const ExcludeRules(
          entries: [ExcludeEntry.pattern('*.log')],
          followGitignore: true,
        ),
      );
      final repositories = _RecordingRepositories(current: current);
      final editor = BackupExcludeRulesEditor(repositories, _NoSettings());

      final edit = await editor.skipPaths(stale, ['/data/locked']);

      expect(edit.previous, current.excludeRules);
      expect(edit.rules.entries.map((entry) => entry.value), [
        '*.log',
        '/data/locked',
      ]);
      expect(repositories.saved.single.id, 'repo-1');
      expect(repositories.saved.single.rules, edit.rules);
    },
  );

  test('Always skip saves nothing when every path is already listed', () async {
    final repositories = _RecordingRepositories();
    final editor = BackupExcludeRulesEditor(repositories, _NoSettings());
    const backup = RepositoryConfig(
      id: 'repo-1',
      name: 'Documents',
      path: '/repo',
      excludeRules: ExcludeRules(entries: [ExcludeEntry.path('/data/locked')]),
    );
    final edit = await editor.skipPaths(backup, ['/data/locked']);
    expect(edit.rules, backup.excludeRules);
    expect(repositories.saved, isEmpty);
  });

  test('the button can hand the path entries the sheet shows', () {
    expect(IgnoreFileType.values.map((type) => type.wireValue), [
      'gitignore',
      'stignore',
    ]);
  });
}
