import 'package:flutter/foundation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';

/// The newest finished backup run of one repository, with what it reported.
/// A clean run gives an object with empty lists, so the amber problem line
/// and the skipped card clear themselves.
@immutable
class LatestBackupRun {
  const LatestBackupRun({
    required this.finishedAt,
    this.ignoreProblems = const [],
    int? ignoreProblemsCount,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
  }) : _ignoreProblemsCount = ignoreProblemsCount;

  final DateTime finishedAt;
  final List<IgnoreProblem> ignoreProblems;
  final int? _ignoreProblemsCount;

  /// Exact number of ignore-file problems, including any past the cap.
  int get ignoreProblemsCount {
    final count = _ignoreProblemsCount;
    return count != null && count > ignoreProblems.length
        ? count
        : ignoreProblems.length;
  }

  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;

  bool get hasIgnoreProblems => ignoreProblems.isNotEmpty;

  bool get hasSkippedFiles => skippedCount > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LatestBackupRun &&
          other.finishedAt == finishedAt &&
          listEquals(other.ignoreProblems, ignoreProblems) &&
          other.ignoreProblemsCount == ignoreProblemsCount &&
          other.skippedCount == skippedCount &&
          listEquals(other.skipped, skipped) &&
          listEquals(other.emptySources, emptySources);

  @override
  int get hashCode => Object.hash(
    finishedAt,
    Object.hashAll(ignoreProblems),
    ignoreProblemsCount,
    skippedCount,
    Object.hashAll(skipped),
    Object.hashAll(emptySources),
  );
}

/// The newest finished folder-sync run of one pair.
@immutable
class LatestSyncPairRun {
  const LatestSyncPairRun({
    required this.finishedAt,
    this.ignoreProblems = const [],
    int? ignoreProblemsCount,
  }) : _ignoreProblemsCount = ignoreProblemsCount;

  final DateTime finishedAt;
  final List<IgnoreProblem> ignoreProblems;
  final int? _ignoreProblemsCount;

  /// Exact number of ignore-file problems, including any past the cap.
  int get ignoreProblemsCount {
    final count = _ignoreProblemsCount;
    return count != null && count > ignoreProblems.length
        ? count
        : ignoreProblems.length;
  }

  bool get hasIgnoreProblems => ignoreProblems.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LatestSyncPairRun &&
          other.finishedAt == finishedAt &&
          listEquals(other.ignoreProblems, ignoreProblems) &&
          other.ignoreProblemsCount == ignoreProblemsCount;

  @override
  int get hashCode => Object.hash(
    finishedAt,
    Object.hashAll(ignoreProblems),
    ignoreProblemsCount,
  );
}
