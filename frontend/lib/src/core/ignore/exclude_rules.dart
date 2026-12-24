import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'ignore_problem.dart';

/// Paths in the Never back up / Never sync lists are stored and
/// shown in slash form on every platform (Windows: `C:/Data/Backups`), like
/// .gitignore style. The engine's matcher accepts both separators on Windows,
/// so existing backslash values keep matching; [context] is injectable so the
/// Windows form can be produced and tested on any host.
String slashFormPath(String path, {p.Context? context}) {
  final ctx = context ?? p.context;
  return ctx.normalize(path).replaceAll(ctx.separator, '/');
}

/// The two kinds of entry in a Never back up / Never sync list.
enum ExcludeEntryKind {
  path('path'),
  pattern('pattern');

  const ExcludeEntryKind(this.wireValue);

  final String wireValue;

  static ExcludeEntryKind? fromWire(Object? value) {
    switch (value) {
      case 'path':
        return ExcludeEntryKind.path;
      case 'pattern':
        return ExcludeEntryKind.pattern;
      default:
        return null;
    }
  }
}

/// One Never back up / Never sync entry.
@immutable
class ExcludeEntry {
  const ExcludeEntry({required this.kind, required this.value});

  const ExcludeEntry.path(this.value) : kind = ExcludeEntryKind.path;

  const ExcludeEntry.pattern(this.value) : kind = ExcludeEntryKind.pattern;

  final ExcludeEntryKind kind;
  final String value;

  Map<String, dynamic> toJson() => {'kind': kind.wireValue, 'value': value};

  static ExcludeEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = ExcludeEntryKind.fromWire(raw['kind']);
    final value = raw['value'];
    if (kind == null || value is! String || value.trim().isEmpty) return null;
    return ExcludeEntry(kind: kind, value: value);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExcludeEntry && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => value;
}

/// The rules of one backup location or sync pair: Never back up / Never sync
/// entries plus the saved ask-once answers.
///
/// `null` follow answers mean "not answered yet"; the engine treats them as
/// `false` for runs. `.syncterignore` has no flag and is always
/// followed.
@immutable
class ExcludeRules {
  const ExcludeRules({
    this.entries = const [],
    this.followGitignore,
    this.followStignore,
  });

  const ExcludeRules.empty()
    : entries = const [],
      followGitignore = null,
      followStignore = null;

  final List<ExcludeEntry> entries;
  final bool? followGitignore;
  final bool? followStignore;

  /// Parses the stored/request JSON exactly as the engine contract does:
  /// invalid or empty content is [ExcludeRules.empty], entries with an
  /// unknown kind or empty value are dropped, wrong follow-answer types are
  /// unanswered. Path entries come back in slash form and a
  /// path stored twice with different separators collapses to one entry —
  /// the stored file itself is not rewritten.
  factory ExcludeRules.fromJson(Object? raw, {p.Context? context}) {
    if (raw is String) return ExcludeRules.fromJsonString(raw);
    if (raw is! Map) return const ExcludeRules.empty();
    final parsedEntries = <ExcludeEntry>[];
    final rawEntries = raw['entries'];
    if (rawEntries is List) {
      final ctx = context ?? p.context;
      for (final item in rawEntries) {
        final entry = ExcludeEntry.fromJson(item);
        if (entry == null) continue;
        if (entry.kind == ExcludeEntryKind.path) {
          final value = slashFormPath(entry.value, context: ctx);
          final duplicate = parsedEntries.any(
            (kept) =>
                kept.kind == ExcludeEntryKind.path &&
                ctx.equals(kept.value, value),
          );
          if (duplicate) continue;
          parsedEntries.add(ExcludeEntry.path(value));
        } else {
          parsedEntries.add(entry);
        }
      }
    }
    return ExcludeRules(
      entries: List.unmodifiable(parsedEntries),
      followGitignore: _boolOrNull(raw['follow_gitignore']),
      followStignore: _boolOrNull(raw['follow_stignore']),
    );
  }

  factory ExcludeRules.fromJsonString(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return const ExcludeRules.empty();
    try {
      return ExcludeRules.fromJson(jsonDecode(text));
    } on Object {
      return const ExcludeRules.empty();
    }
  }

  static bool? _boolOrNull(Object? value) => value is bool ? value : null;

  Map<String, dynamic> toJson() => {
    'entries': entries.map((entry) => entry.toJson()).toList(growable: false),
    'follow_gitignore': followGitignore,
    'follow_stignore': followStignore,
  };

  String toJsonString() => jsonEncode(toJson());

  bool get isEmpty =>
      entries.isEmpty && followGitignore == null && followStignore == null;

  bool get isNotEmpty => !isEmpty;

  int get pathCount =>
      entries.where((entry) => entry.kind == ExcludeEntryKind.path).length;

  int get patternCount =>
      entries.where((entry) => entry.kind == ExcludeEntryKind.pattern).length;

  /// Appends [entry]; an empty value or an exact duplicate is a no-op.
  /// Path entries are stored in slash form; two paths that are
  /// the same location under [context] count as one.
  ExcludeRules add(ExcludeEntry entry, {p.Context? context}) {
    if (entry.value.trim().isEmpty) return this;
    if (entry.kind == ExcludeEntryKind.pattern) {
      final normalized = ExcludeEntry.pattern(entry.value.trim());
      if (entries.contains(normalized)) return this;
      return copyWithEntries([...entries, normalized]);
    }
    final ctx = context ?? p.context;
    final normalized = ExcludeEntry.path(
      slashFormPath(entry.value, context: ctx),
    );
    final duplicate = entries.any(
      (existing) =>
          existing.kind == ExcludeEntryKind.path &&
          ctx.equals(existing.value, normalized.value),
    );
    if (duplicate) return this;
    return copyWithEntries([...entries, normalized]);
  }

  ExcludeRules addPath(String path, {p.Context? context}) => add(
    ExcludeEntry(kind: ExcludeEntryKind.path, value: path),
    context: context,
  );

  ExcludeRules addPattern(String pattern) =>
      add(ExcludeEntry(kind: ExcludeEntryKind.pattern, value: pattern));

  /// Adds every path that is not already listed; returns the new rules and
  /// the rules before so the caller can offer Undo.
  ExcludeRulesEdit addSkippedPaths(
    Iterable<String> paths, {
    p.Context? context,
  }) {
    var next = this;
    for (final path in paths) {
      next = next.addPath(path, context: context);
    }
    return ExcludeRulesEdit(rules: next, previous: this);
  }

  /// Removes the entry at [index]. The result carries the previous rules so
  /// the caller can restore them for Undo.
  ExcludeRulesRemoval removeAt(int index) {
    if (index < 0 || index >= entries.length) {
      return ExcludeRulesRemoval(rules: this, previous: this, removed: null);
    }
    final next = [...entries]..removeAt(index);
    return ExcludeRulesRemoval(
      rules: copyWithEntries(next),
      previous: this,
      removed: entries[index],
    );
  }

  /// Puts the entry of [removal] back where it was. Other edits since the
  /// removal stay.
  ExcludeRules undo(ExcludeRulesRemoval removal) {
    final removed = removal.removed;
    if (removed == null || entries.contains(removed)) return this;
    final at = removal.previous.entries.indexOf(removed);
    return copyWithEntries(
      [...entries]..insert(at < entries.length ? at : entries.length, removed),
    );
  }

  ExcludeRules copyWithEntries(List<ExcludeEntry> entries) => ExcludeRules(
    entries: List.unmodifiable(entries),
    followGitignore: followGitignore,
    followStignore: followStignore,
  );

  /// Sets the `.gitignore` answer; `null` means unanswered.
  ExcludeRules withFollowGitignore(bool? value) => ExcludeRules(
    entries: entries,
    followGitignore: value,
    followStignore: followStignore,
  );

  /// Sets the `.stignore` answer; `null` means unanswered.
  ExcludeRules withFollowStignore(bool? value) => ExcludeRules(
    entries: entries,
    followGitignore: followGitignore,
    followStignore: value,
  );

  /// Answers one file type with [follow].
  ExcludeRules withAnswer(IgnoreFileType type, bool? follow) => switch (type) {
    IgnoreFileType.gitignore => withFollowGitignore(follow),
    IgnoreFileType.stignore => withFollowStignore(follow),
  };

  /// The saved answer for [type], or null when unanswered.
  bool? answerFor(IgnoreFileType type) => switch (type) {
    IgnoreFileType.gitignore => followGitignore,
    IgnoreFileType.stignore => followStignore,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExcludeRules &&
          listEquals(other.entries, entries) &&
          other.followGitignore == followGitignore &&
          other.followStignore == followStignore;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(entries), followGitignore, followStignore);

  @override
  String toString() => 'ExcludeRules(${toJsonString()})';
}

/// New rules plus the rules they replaced, shared by edits that offer Undo.
@immutable
class ExcludeRulesEdit {
  const ExcludeRulesEdit({required this.rules, required this.previous});

  final ExcludeRules rules;
  final ExcludeRules previous;
}

/// Result of removing one entry: the new rules, the rules before removal and
/// the removed entry (null when [ExcludeRules.removeAt] had no entry).
@immutable
class ExcludeRulesRemoval extends ExcludeRulesEdit {
  const ExcludeRulesRemoval({
    required super.rules,
    required super.previous,
    required this.removed,
  });

  final ExcludeEntry? removed;
}
