import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:syncter/src/core/ignore/exclude_rules.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';

void main() {
  test('tri-state follow answers round-trip through JSON', () {
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/Users/me/Videos/raw'),
        ExcludeEntry.pattern('*.tmp'),
      ],
      followGitignore: true,
    );
    final decoded = ExcludeRules.fromJson(rules.toJson());
    expect(decoded, rules);
    expect(decoded.followGitignore, isTrue);
    expect(decoded.followStignore, isNull);
    expect(decoded.entries.map((entry) => entry.kind), [
      ExcludeEntryKind.path,
      ExcludeEntryKind.pattern,
    ]);
  });

  test('JSON keeps all three contract keys and null answers', () {
    const rules = ExcludeRules(entries: [ExcludeEntry.pattern('build/**')]);
    final map = rules.toJson();
    expect(
      map.keys,
      containsAll(['entries', 'follow_gitignore', 'follow_stignore']),
    );
    expect(map['follow_gitignore'], isNull);
    expect(map['follow_stignore'], isNull);
    final raw = jsonDecode(rules.toJsonString()) as Map<String, dynamic>;
    expect(raw['entries'], [
      {'kind': 'pattern', 'value': 'build/**'},
    ]);
  });

  test('invalid or empty stored JSON parses as empty rules', () {
    for (final raw in [null, '', '   ', 'not json', '[]', '{"entries":"x"}']) {
      expect(
        ExcludeRules.fromJsonString(raw),
        const ExcludeRules.empty(),
        reason: 'raw=$raw',
      );
    }
  });

  test('unknown kinds and empty values are dropped', () {
    final rules = ExcludeRules.fromJson({
      'entries': [
        {'kind': 'path', 'value': ''},
        {'kind': 'glob', 'value': '*.tmp'},
        {'kind': 'pattern', 'value': '*.log'},
      ],
      'follow_gitignore': 'yes',
      'follow_stignore': false,
    });
    expect(rules.entries, [const ExcludeEntry.pattern('*.log')]);
    expect(rules.followGitignore, isNull);
    expect(rules.followStignore, isFalse);
  });

  test('add trims patterns, ignores duplicates and empty values', () {
    var rules = const ExcludeRules.empty();
    rules = rules.addPattern('  *.tmp  ');
    rules = rules.addPattern('*.tmp');
    rules = rules.addPath('   ');
    expect(rules.entries, [const ExcludeEntry.pattern('*.tmp')]);
    expect(rules.patternCount, 1);
    expect(rules.pathCount, 0);
  });

  test('remove returns the previous rules for Undo', () {
    const rules = ExcludeRules(
      entries: [ExcludeEntry.path('/a'), ExcludeEntry.pattern('*.tmp')],
    );
    final removal = rules.removeAt(0);
    expect(removal.rules.entries, [const ExcludeEntry.pattern('*.tmp')]);
    expect(removal.removed, const ExcludeEntry.path('/a'));
    expect(removal.rules.undo(removal), rules);
    expect(rules.removeAt(9).rules, rules);
  });

  test('undo puts one entry back and keeps the edits made since', () {
    const rules = ExcludeRules(
      entries: [
        ExcludeEntry.path('/a'),
        ExcludeEntry.path('/b'),
        ExcludeEntry.path('/c'),
      ],
    );
    final removal = rules.removeAt(1);
    final later = removal.rules
        .addPath('/d')
        .withAnswer(IgnoreFileType.gitignore, true);
    final undone = later.undo(removal);
    expect(undone.entries, [
      const ExcludeEntry.path('/a'),
      const ExcludeEntry.path('/b'),
      const ExcludeEntry.path('/c'),
      const ExcludeEntry.path('/d'),
    ]);
    expect(undone.followGitignore, isTrue);
    expect(undone.undo(removal), undone, reason: 'an entry comes back once');

    final last = rules.removeAt(2);
    expect(const ExcludeRules.empty().undo(last).entries, [
      const ExcludeEntry.path('/c'),
    ]);
  });

  test('answerFor / withAnswer use the tri-state field', () {
    const rules = ExcludeRules();
    expect(rules.answerFor(IgnoreFileType.gitignore), isNull);
    final followed = rules.withAnswer(IgnoreFileType.gitignore, true);
    expect(followed.followGitignore, isTrue);
    expect(followed.followStignore, isNull);
    final skipped = followed.withAnswer(IgnoreFileType.gitignore, false);
    expect(skipped.followGitignore, isFalse);
    final cleared = skipped.withAnswer(IgnoreFileType.gitignore, null);
    expect(cleared.followGitignore, isNull);
  });

  test('addSkippedPaths adds each path once and returns the old rules', () {
    const rules = ExcludeRules(entries: [ExcludeEntry.path('/a')]);
    final edit = rules.addSkippedPaths(['/a', '/b', '/b']);
    expect(edit.rules.entries, [
      const ExcludeEntry.path('/a'),
      const ExcludeEntry.path('/b'),
    ]);
    expect(edit.previous, rules);
  });

  test('add stores a Windows path in slash form and adds it once', () {
    var rules = const ExcludeRules.empty();
    rules = rules.addPath(r'C:\Data\Backups\', context: p.windows);
    expect(rules.entries, [const ExcludeEntry.path('C:/Data/Backups')]);
    rules = rules.addPath('C:/Data/Backups', context: p.windows);
    expect(rules.entries, [
      const ExcludeEntry.path('C:/Data/Backups'),
    ], reason: 'the same path under its Windows form is not appended twice');
  });

  // For the same input, slashFormPath with a context must give
  // the same string as Go's filepath.ToSlash(filepath.Clean(path)) on that
  // platform (go/internal/scheduler/backup.go, go/internal/ignore). On POSIX
  // a backslash is a legal file name character and must survive untouched.
  test('slashFormPath matches the Go side on every required case', () {
    const cases = <List<String>>[
      // input, Windows result, POSIX result
      [r'C:\Data\Backups\', 'C:/Data/Backups', r'C:\Data\Backups\'],
      ['c:/data/', 'c:/data', 'c:/data'],
      [r'C:\', 'C:/', r'C:\'],
      [r'\\server\share\dir', '//server/share/dir', r'\\server\share\dir'],
      [r'C:\Users\x\..\Backups', 'C:/Users/Backups', r'C:\Users\x\..\Backups'],
      [r'C:\Data\Backups\\', 'C:/Data/Backups', r'C:\Data\Backups\\'],
      [r'C:\Data\.\Backups', 'C:/Data/Backups', r'C:\Data\.\Backups'],
      [r'C:\Data/Backups\', 'C:/Data/Backups', r'C:\Data/Backups\'],
      ['/a/b/../c', '/a/c', '/a/c'],
      ['/Users/me/Videos/raw/', '/Users/me/Videos/raw', '/Users/me/Videos/raw'],
      [r'dir\name', 'dir/name', r'dir\name'],
    ];
    for (final row in cases) {
      expect(
        slashFormPath(row[0], context: p.windows),
        row[1],
        reason: 'windows: ${row[0]}',
      );
      expect(
        slashFormPath(row[0], context: p.posix),
        row[2],
        reason: 'posix: ${row[0]}',
      );
    }
  });

  test('patterns keep their backslashes (the engine escapes there)', () {
    var rules = const ExcludeRules.empty();
    rules = rules.addPattern(r'a\b');
    rules = rules.addPath(r'C:\Data', context: p.windows);
    expect(rules.entries, [
      const ExcludeEntry.pattern(r'a\b'),
      const ExcludeEntry.path('C:/Data'),
    ]);
    final decoded = ExcludeRules.fromJson({
      'entries': [
        {'kind': 'pattern', 'value': r'keep\me'},
        {'kind': 'path', 'value': r'C:\Data'},
      ],
    }, context: p.windows);
    expect(decoded.entries, [
      const ExcludeEntry.pattern(r'keep\me'),
      const ExcludeEntry.path('C:/Data'),
    ]);
  });

  test('POSIX keeps a case- or backslash-differing entry, drops only the '
      'same-location duplicate', () {
    final rules = ExcludeRules.fromJson({
      'entries': [
        {'kind': 'path', 'value': '/Users/me/Videos'},
        {'kind': 'path', 'value': '/Users/me/Videos/'},
        {'kind': 'path', 'value': '/Users/me/videos'},
        {'kind': 'path', 'value': r'C:\raw'},
      ],
    }, context: p.posix);
    expect(rules.entries, [
      const ExcludeEntry.path('/Users/me/Videos'),
      const ExcludeEntry.path('/Users/me/videos'),
      const ExcludeEntry.path(r'C:\raw'),
    ]);
  });

  test('fromJson returns slash form and drops a mixed-slash duplicate', () {
    final rules = ExcludeRules.fromJson({
      'entries': [
        {'kind': 'path', 'value': r'C:\Data\Backups'},
        {'kind': 'path', 'value': 'C:/Data/Backups'},
        {'kind': 'pattern', 'value': '*.log'},
      ],
    }, context: p.windows);
    expect(rules.entries, [
      const ExcludeEntry.path('C:/Data/Backups'),
      const ExcludeEntry.pattern('*.log'),
    ]);
    expect(
      ExcludeRules.fromJson({
        'entries': [
          {'kind': 'path', 'value': r'C:\Users\me\raw'},
        ],
      }, context: p.windows).entries,
      [const ExcludeEntry.path('C:/Users/me/raw')],
      reason: 'a lone stored backslash path is shown in slash form',
    );
  });
}
