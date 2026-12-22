import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ignore/ignore_problem.dart';

void main() {
  test('maps every kind to the approved subtitle', () {
    const line = IgnoreProblem(
      file: '/Users/me/Documents/.stignore',
      kind: IgnoreProblemKind.invalidLine,
      line: 3,
    );
    expect(line.subtitle, "Line 3 · This line can't be read");
    expect(line.title, '/Users/me/Documents/.stignore');

    const unreadable = IgnoreProblem(
      file: '/Users/me/Documents/.syncterignore',
      kind: IgnoreProblemKind.unreadable,
    );
    expect(unreadable.subtitle, "This file can't be read");

    IgnoreProblem include(IgnoreProblemKind kind) =>
        IgnoreProblem(file: '/a/.stignore', kind: kind, include: 'extra.txt');
    expect(
      include(IgnoreProblemKind.includeMissing).subtitle,
      'Include “extra.txt” not found',
    );
    expect(
      include(IgnoreProblemKind.includeUnreadable).subtitle,
      "Include “extra.txt” can't be read",
    );
    expect(
      include(IgnoreProblemKind.includeDuplicate).subtitle,
      'Include “extra.txt” is listed twice',
    );
    expect(
      include(IgnoreProblemKind.includeCycle).subtitle,
      'Include “extra.txt” loops back',
    );

    const many = IgnoreProblem(
      file: '/a/.stignore',
      kind: IgnoreProblemKind.tooManyRules,
    );
    expect(many.subtitle, 'More than 10,000 rules · the rest are ignored');
  });

  test('parses engine payloads and tolerates malformed entries', () {
    final problems = IgnoreProblem.listFromJson([
      {'file': '/a/.stignore', 'line': 2, 'kind': 'invalid_line'},
      {'file': '/a/.stignore', 'kind': 'include_missing', 'include': 'x'},
      {'file': '/a/.stignore', 'kind': 'unknown_kind'},
      {'kind': 'unreadable'},
      'not a map',
    ]);
    expect(problems.length, 2);
    expect(problems.first.kind, IgnoreProblemKind.invalidLine);
    expect(problems.first.line, 2);
    expect(problems.last.kind, IgnoreProblemKind.includeMissing);
    expect(problems.last.include, 'x');
    expect(problems.last.line, 0);
  });

  test('reads the exact count when the problem list is capped', () {
    final report = IgnoreProblemReport.fromJson([
      {'file': '/a/.stignore', 'line': 1, 'kind': 'invalid_line'},
      {'file': '/a/.stignore', 'line': 2, 'kind': 'invalid_line'},
    ], count: 205);
    expect(report.problems, hasLength(2));
    expect(report.count, 205);
    final uncapped = IgnoreProblemReport.fromJson([
      {'file': '/a/.stignore', 'kind': 'unreadable'},
    ]);
    expect(uncapped.count, 1);
    final cappedIgnored = IgnoreProblemReport.fromJson(
      const [],
      count: 3,
    );
    expect(cappedIgnored.count, 3);
    expect(const IgnoreProblemReport.empty().count, 0);
  });

  test('human warning strings match the CLI lines', () {
    const problem = IgnoreProblem(
      file: '/a/.stignore',
      kind: IgnoreProblemKind.includeCycle,
      include: 'loop.txt',
    );
    expect(
      problem.warning,
      'ignore file /a/.stignore: include "loop.txt": cycle',
    );
    const line = IgnoreProblem(
      file: '/a/.stignore',
      kind: IgnoreProblemKind.invalidLine,
      line: 1,
    );
    expect(line.warning, 'ignore file /a/.stignore: line 1: invalid pattern');
    const outside = IgnoreProblem(
      file: '/a/.stignore',
      kind: IgnoreProblemKind.invalidLine,
      line: 4,
      include: '../shared.txt',
    );
    expect(
      outside.warning,
      'ignore file /a/.stignore: line 4: include "../shared.txt": outside folder',
    );
  });
}
