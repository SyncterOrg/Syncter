import 'package:flutter/foundation.dart';

/// The two ignore files Syncter asks about once.
enum IgnoreFileType {
  gitignore('gitignore', '.gitignore'),
  stignore('stignore', '.stignore');

  const IgnoreFileType(this.wireValue, this.fileName);

  final String wireValue;
  final String fileName;

  static IgnoreFileType? fromWire(Object? value) => switch (value) {
    'gitignore' => IgnoreFileType.gitignore,
    'stignore' => IgnoreFileType.stignore,
    _ => null,
  };
}

/// Kind of a non-fatal ignore-file problem, as the engine reports it
/// Contract field `ignore_problems[].kind`.
enum IgnoreProblemKind {
  invalidLine('invalid_line'),
  unreadable('unreadable'),
  includeMissing('include_missing'),
  includeUnreadable('include_unreadable'),
  includeDuplicate('include_duplicate'),
  includeCycle('include_cycle'),
  tooManyRules('too_many_rules');

  const IgnoreProblemKind(this.wireValue);

  final String wireValue;

  static IgnoreProblemKind? fromWire(Object? value) {
    for (final kind in IgnoreProblemKind.values) {
      if (kind.wireValue == value) return kind;
    }
    return null;
  }
}

/// One ignore-file problem of a backup or folder-sync run.
///
/// [file] is the ignore file that holds the problem; [line] is 1-based and
/// omitted from the engine payload when unknown; [include] names the
/// `#include` target for the include kinds.
@immutable
class IgnoreProblem {
  const IgnoreProblem({
    required this.file,
    required this.kind,
    this.line = 0,
    this.include = '',
  });

  final String file;
  final IgnoreProblemKind kind;
  final int line;
  final String include;

  /// The row title: the ignore file path.
  String get title => file;

  /// The approved subtitle for this problem.
  String get subtitle => switch (kind) {
    IgnoreProblemKind.invalidLine =>
      line > 0
          ? "Line $line · This line can't be read"
          : "This line can't be read",
    IgnoreProblemKind.unreadable => "This file can't be read",
    IgnoreProblemKind.includeMissing => 'Include “$include” not found',
    IgnoreProblemKind.includeUnreadable => "Include “$include” can't be read",
    IgnoreProblemKind.includeDuplicate => 'Include “$include” is listed twice',
    IgnoreProblemKind.includeCycle => 'Include “$include” loops back',
    IgnoreProblemKind.tooManyRules =>
      'More than 10,000 rules · the rest are ignored',
  };

  /// The engine's human string for logs and the CLI.
  String get warning => switch (kind) {
    IgnoreProblemKind.invalidLine =>
      line > 0 && include.isNotEmpty
          ? 'ignore file $file: line $line: include "$include": outside folder'
          : line > 0
          ? 'ignore file $file: line $line: invalid pattern'
          : 'ignore file $file: invalid pattern',
    IgnoreProblemKind.unreadable => 'ignore file $file: cannot read',
    IgnoreProblemKind.includeMissing =>
      'ignore file $file: include "$include": missing',
    IgnoreProblemKind.includeUnreadable =>
      'ignore file $file: include "$include": cannot read',
    IgnoreProblemKind.includeDuplicate =>
      'ignore file $file: include "$include": duplicate',
    IgnoreProblemKind.includeCycle =>
      'ignore file $file: include "$include": cycle',
    IgnoreProblemKind.tooManyRules =>
      'ignore file $file: too many rules (limit 10000)',
  };

  static IgnoreProblem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final file = (raw['file'] ?? '').toString();
    final kind = IgnoreProblemKind.fromWire(raw['kind']);
    if (file.isEmpty || kind == null) return null;
    final rawLine = raw['line'];
    final line = rawLine is num ? rawLine.toInt() : 0;
    return IgnoreProblem(
      file: file,
      kind: kind,
      line: line > 0 ? line : 0,
      include: (raw['include'] ?? '').toString(),
    );
  }

  /// Parses `data.ignore_problems` from an engine response, a job record or
  /// `sync_runs.stats_json`. Anything malformed yields an empty list.
  static List<IgnoreProblem> listFromJson(Object? raw) {
    if (raw is! List) return const [];
    final problems = <IgnoreProblem>[];
    for (final item in raw) {
      final problem = IgnoreProblem.fromJson(item);
      if (problem != null) problems.add(problem);
    }
    return List.unmodifiable(problems);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreProblem &&
          other.file == file &&
          other.kind == kind &&
          other.line == line &&
          other.include == include;

  @override
  int get hashCode => Object.hash(file, kind, line, include);

  @override
  String toString() => warning;
}

/// The ignore-file problems reported for one run, plus the exact total when
/// the engine capped the list (`ignore_problems_count`, at most 200 shown).
@immutable
class IgnoreProblemReport {
  const IgnoreProblemReport({this.problems = const [], int? count})
    : _count = count;

  const IgnoreProblemReport.empty() : problems = const [], _count = null;

  final List<IgnoreProblem> problems;
  final int? _count;

  /// Exact number of distinct problems; the list may be capped at 200.
  int get count =>
      _count != null && _count > problems.length ? _count : problems.length;

  bool get isEmpty => problems.isEmpty;

  bool get isNotEmpty => problems.isNotEmpty;

  /// Parses `ignore_problems` and its optional `ignore_problems_count`.
  factory IgnoreProblemReport.fromJson(Object? raw, {Object? count}) {
    final problems = IgnoreProblem.listFromJson(raw);
    final parsed = _parseCount(count);
    return IgnoreProblemReport(
      problems: problems,
      count: parsed == null || parsed < problems.length
          ? problems.length
          : parsed,
    );
  }

  static int? _parseCount(Object? raw) =>
      raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}');

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreProblemReport &&
          listEquals(other.problems, problems) &&
          other.count == count;

  @override
  int get hashCode => Object.hash(Object.hashAll(problems), count);
}
