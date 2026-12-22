import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';

void main() {
  test('BackupResult parses ignore-file problems', () {
    final result = BackupResult.fromData({
      'snapshot_id': 'abc',
      'ignore_problems': [
        {'file': '/data/.stignore', 'line': 2, 'kind': 'invalid_line'},
        {'file': '/data/.stignore', 'kind': 'include_missing', 'include': 'x'},
      ],
    });
    expect(result.ignoreProblems, hasLength(2));
    expect(result.ignoreProblems.first.kind, IgnoreProblemKind.invalidLine);
    expect(result.ignoreProblems.last.include, 'x');
    expect(BackupResult.fromData(const {}).ignoreProblems, isEmpty);
  });

  test('BackupRequest carries exclude_rules both ways', () {
    const rules = ExcludeRules(
      entries: [ExcludeEntry.path('/a/raw'), ExcludeEntry.pattern('*.tmp')],
      followGitignore: true,
    );
    final request = const BackupRequest(
      sources: ['/a'],
      backupId: 'pw',
    ).copyWith(excludeRules: rules);
    final map = request.toMap();
    expect(map['exclude_rules'], rules.toJson());
    final round = BackupRequest.fromMap(map);
    expect(round.excludeRules, rules);
    // Absent/invalid input parses as the empty object.
    expect(
      BackupRequest.fromMap({
        'sources': ['/a'],
      }).excludeRules,
      const ExcludeRules.empty(),
    );
  });

  test('BackupResult parses skipped files and empty sources', () {
    final result = BackupResult.fromData({
      'snapshot_id': 'abc123',
      'snapshot_skipped': false,
      'dry_run': false,
      'skipped_count': 650,
      'skipped': [
        {'path': '/data/locked', 'reason': 'permission'},
        {'path': '/data/open.db', 'reason': 'in_use'},
      ],
      'empty_sources': ['/data/empty'],
      'all_excluded': false,
      'tree_by_path': {},
    });
    expect(result.snapshotId, 'abc123');
    expect(result.snapshotSkipped, isFalse);
    expect(result.skippedCount, 650);
    expect(result.hasSkippedFiles, isTrue);
    expect(result.skipped.map((entry) => entry.path), [
      '/data/locked',
      '/data/open.db',
    ]);
    expect(result.skipped.map((entry) => entry.reason), [
      'permission',
      'in_use',
    ]);
    expect(result.emptySources, ['/data/empty']);
    expect(result.allExcluded, isFalse);
  });

  test('BackupResult reads an all-excluded run and missing fields', () {
    final excluded = BackupResult.fromData({'all_excluded': true});
    expect(excluded.allExcluded, isTrue);
    expect(excluded.skippedCount, 0);
    expect(excluded.skipped, isEmpty);
    expect(excluded.emptySources, isEmpty);
  });

  test('FfiException carries unreadable sources and allExcluded', () {
    const error = FfiException(
      'cannot read selected sources',
      code: 'SOURCE_UNREADABLE',
      data: {
        'unreadable': [
          {'path': '/data/locked', 'reason': 'permission'},
          {'path': '/data/gone', 'reason': 'missing'},
        ],
        'all_excluded': true,
      },
    );
    expect(error.retryable, isFalse);
    expect(error.unreadable.length, 2);
    expect(error.unreadable.first.path, '/data/locked');
    expect(error.unreadable.first.reason, 'permission');
    expect(error.unreadable.last.reason, 'missing');
    expect(error.allExcluded, isTrue);
    expect(error.emptySources, isEmpty);
  });

  test('BackupRequest carries pre_skipped both ways', () {
    const request = BackupRequest(
      sources: ['/iCloud/Work'],
      backupId: 'pw',
      preSkipped: [
        BackupPathIssue(path: '/iCloud/Work/a.pages', reason: 'other'),
        BackupPathIssue(path: '/iCloud/Work/b.pdf', reason: 'permission'),
      ],
    );
    final map = request.toMap();
    expect(map['pre_skipped'], [
      {'path': '/iCloud/Work/a.pages', 'reason': 'other'},
      {'path': '/iCloud/Work/b.pdf', 'reason': 'permission'},
    ]);
    final round = BackupRequest.fromMap(map);
    expect(round.preSkipped.length, 2);
    expect(round.preSkipped.first.path, '/iCloud/Work/a.pages');
    expect(round.preSkipped.last.reason, 'permission');
    const empty = BackupRequest(sources: ['/a'], backupId: 'pw');
    expect(empty.toMap().containsKey('pre_skipped'), isFalse);
  });
}
