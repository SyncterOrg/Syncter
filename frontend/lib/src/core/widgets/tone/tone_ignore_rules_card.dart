import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_links.dart';
import '../../ffi/repository.dart';
import '../../ignore/exclude_rules.dart';
import '../../ignore/ignore_problem.dart';
import '../../platform/folder_display.dart';
import '../../platform_detection.dart';
import '../../utils/user_facing_errors.dart';
import '../../theme/app_theme.dart';
import '../app_icons.dart';
import 'tone_button.dart';
import 'tone_card.dart';
import 'tone_icon_button.dart';
import 'tone_row.dart';
import 'tone_section_header.dart';
import 'tone_sheet.dart';
import 'tone_tokens.dart';

/// The shared Never back up / Never sync card.
///
/// Design geometry: entry rows 52 px on phones and 56 px on computers, an
/// "Add path" row 64 px, then one 64 px switch row per ignore file that was
/// found. Entries are removed on tap; the caller shows the Undo toast.
class ToneIgnoreRulesCard extends StatelessWidget {
  const ToneIgnoreRulesCard({
    super.key,
    required this.entries,
    this.entryHeight = 52,
    this.onAddPath,
    this.onRemove,
    this.showGitignore = false,
    this.showStignore = false,
    this.followGitignore = false,
    this.followStignore = false,
    this.onFollowGitignoreChanged,
    this.onFollowStignoreChanged,
    this.enabled = true,
    this.semanticPrefix = 'Never back up',
  });

  final List<ExcludeEntry> entries;
  final double entryHeight;
  final VoidCallback? onAddPath;
  final ValueChanged<int>? onRemove;
  final bool showGitignore;
  final bool showStignore;
  final bool followGitignore;
  final bool followStignore;
  final ValueChanged<bool>? onFollowGitignoreChanged;
  final ValueChanged<bool>? onFollowStignoreChanged;
  final bool enabled;

  /// Read by screen readers, e.g. "Never back up, node_modules".
  final String semanticPrefix;

  /// The name a row shows: paths shorten the home folder, patterns stay as typed.
  static String labelFor(ExcludeEntry entry) =>
      entry.kind == ExcludeEntryKind.path
      ? friendlyFolderPath(entry.value)
      : entry.value;

  /// The quiet rules line: "Never backs up 3 paths · Follows .gitignore"
  /// Or "No exclude rules".
  static String rulesLine(ExcludeRules rules, {required bool sync}) {
    final parts = <String>[];
    if (rules.entries.isNotEmpty) {
      final count = rules.entries.length;
      final noun = count == 1 ? 'path' : 'paths';
      parts.add(
        sync ? 'Never syncs $count $noun' : 'Never backs up $count $noun',
      );
    }
    final follows = <String>[
      if (rules.followGitignore == true) '.gitignore',
      if (rules.followStignore == true) '.stignore',
    ];
    if (follows.isNotEmpty) {
      parts.add(
        follows.length == 1
            ? 'Follows ${follows.single}'
            : 'Follows ${follows.join(' and ')}',
      );
    }
    return parts.isEmpty ? 'No exclude rules' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    final dividerPosition = <int>[];
    final children = <Widget>[];
    for (var i = 0; i < entries.length; i++) {
      if (i > 0) dividerPosition.add(children.length);
      final entry = entries[i];
      children.add(
        _EntryRow(
          label: labelFor(entry),
          height: entryHeight,
          semanticLabel: '$semanticPrefix, ${labelFor(entry)}',
          onRemove: enabled && onRemove != null ? () => onRemove!(i) : null,
        ),
      );
    }
    dividerPosition.add(children.length);
    children.add(_AddPathRow(onTap: enabled ? onAddPath : null));
    if (showGitignore) {
      dividerPosition.add(children.length);
      children.add(
        _SwitchRow(
          title: 'Follow .gitignore rules',
          value: followGitignore,
          onChanged: enabled ? onFollowGitignoreChanged : null,
        ),
      );
    }
    if (showStignore) {
      dividerPosition.add(children.length);
      children.add(
        _SwitchRow(
          title: 'Follow .stignore rules',
          value: followStignore,
          onChanged: enabled ? onFollowStignoreChanged : null,
        ),
      );
    }

    return ToneCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++)
            Stack(
              children: [
                children[i],
                if (dividerPosition.contains(i))
                  Positioned(
                    top: 0,
                    left: 16,
                    right: 0,
                    child: Divider(height: 1, thickness: 1, color: mono.line),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.label,
    required this.height,
    required this.semanticLabel,
    required this.onRemove,
  });

  final String label;
  final double height;
  final String semanticLabel;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                // Design `_rules_card`: entry text 15 / 400 on both phones
                // and computers.
                style: context.toneRowTitle.copyWith(
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ToneIconButton(
              icon: 'x',
              size: 30,
              iconSize: 16,
              tooltip: 'Remove $label',
              semanticLabel: 'Remove $label',
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _AddPathRow extends StatelessWidget {
  const _AddPathRow({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    // A phone's picker gives a copy of a file, not its place.
    final how = isPhonePlatform()
        ? 'Choose a folder, or type a pattern.'
        : 'Choose a file or folder, or type a pattern.';
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: 'Add path. $how',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
            child: Row(
              children: [
                QuietGlyph(
                  'plus',
                  size: 18,
                  color: onTap == null ? mono.faint : mono.muted,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Add path',
                        style: context.toneRowTitle.copyWith(
                          fontWeight: FontWeight.w400,
                          color: onTap == null ? mono.faint : mono.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        how,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.toneBody.copyWith(
                          fontSize: 12.5,
                          height: 17 / 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                QuietGlyph('chevron-right', size: 16, color: mono.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    // Same geometry as ToneToggleRow, with the card's own hairline.
    return _SwitchBody(title: title, value: value, onChanged: onChanged);
  }
}

class _SwitchBody extends StatelessWidget {
  const _SwitchBody({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: title,
      toggled: value,
      enabled: enabled,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    // Design `_switch_row`: 15 / 400, like the entry rows.
                    style: context.toneRowTitle.copyWith(
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                _CardToggle(value: value),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 44 × 26 switch drawn without its own tap handling (the row owns it).
class _CardToggle extends StatelessWidget {
  const _CardToggle({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: 44,
      height: 26,
      decoration: BoxDecoration(
        color: value ? null : mono.track,
        gradient: value ? ToneRole.device.gradient : null,
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Container(
        width: 20,
        height: 20,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// The quiet line under the card: `.syncterignore` is always followed, with
/// "How it works" at the right edge.
class ToneIgnoreRulesNote extends StatelessWidget {
  const ToneIgnoreRulesNote({super.key, this.onHowItWorks});

  final VoidCallback? onHowItWorks;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            '.syncterignore files are always followed.',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 12,
              height: 17 / 12,
              color: mono.muted,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          button: true,
          link: true,
          label: 'How it works',
          onTap: onHowItWorks,
          excludeSemantics: true,
          child: InkWell(
            onTap: onHowItWorks,
            borderRadius: BorderRadius.circular(4),
            child: Text(
              'How it works',
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 17 / 12,
                fontWeight: FontWeight.w600,
                color: ToneRole.device.accent(Theme.of(context).brightness),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Opens the consumer docs page in the browser.
  static Future<void> openDocs() async {
    try {
      await launchUrl(
        Uri.parse(AppLinks.ignoreRules),
        mode: LaunchMode.externalApplication,
      );
    } on Object catch (error) {
      debugPrint('[IgnoreRules] docs link failed: $error');
    }
  }
}

/// Quiet rules line on Backup detail and the sync pair page.
class ToneExcludeRulesLine extends StatelessWidget {
  const ToneExcludeRulesLine({
    super.key,
    required this.rules,
    this.sync = false,
  });

  final ExcludeRules rules;
  final bool sync;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Text(
      ToneIgnoreRulesCard.rulesLine(rules, sync: sync),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 12.5,
        height: 17 / 12.5,
        color: mono.muted,
      ),
    );
  }
}

/// Amber line under the rules line while the last run hit ignore-file
/// problems, skipped files, or both. Opens the
/// problems sheet / side panel, or the skipped-files list when the run only
/// skipped files.
class ToneIgnoreProblemsLine extends StatelessWidget {
  const ToneIgnoreProblemsLine({
    super.key,
    required this.problems,
    this.count,
    this.skipped = const [],
    this.skippedCount,
    this.sync = false,
    this.finishedAt,
    this.onEditRules,
    this.skippedSubject,
    this.onSkippedTryAgain,
    this.onSkippedAlwaysSkip,
  });

  final List<IgnoreProblem> problems;

  /// Exact total when the engine capped [problems]; defaults to its length.
  final int? count;
  final List<BackupPathIssue> skipped;

  /// Exact total when the engine capped [skipped]; defaults to its length.
  final int? skippedCount;
  final bool sync;
  final DateTime? finishedAt;
  final VoidCallback? onEditRules;

  /// Pair name the skipped-files sheet subtitle reads, e.g. "The rest of
  /// Photo edits is synced.".
  final String? skippedSubject;
  final VoidCallback? onSkippedTryAgain;
  final VoidCallback? onSkippedAlwaysSkip;

  @override
  Widget build(BuildContext context) {
    final skippedTotal = skippedCount ?? skipped.length;
    if (problems.isEmpty && skippedTotal == 0) return const SizedBox.shrink();
    final total = count ?? problems.length;
    final label = problems.isEmpty
        ? '$skippedTotal ${skippedTotal == 1 ? 'file' : 'files'} skipped · View'
        : skippedTotal > 0
        ? '$skippedTotal skipped · $total warnings · View'
        : '$total ignore-file ${total == 1 ? 'problem' : 'problems'} · View';
    return Semantics(
      button: true,
      label: label,
      onTap: () => _open(context),
      excludeSemantics: true,
      child: InkWell(
        onTap: () => _open(context),
        borderRadius: BorderRadius.circular(4),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12.5,
            height: 17 / 12.5,
            fontWeight: FontWeight.w500,
            color: ToneRole.amber.accent(Theme.of(context).brightness),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    if (problems.isEmpty) {
      showSyncSkippedFilesSheet(
        context,
        skipped: skipped,
        skippedCount: skippedCount ?? skipped.length,
        subject: skippedSubject ?? '',
        onTryAgain: onSkippedTryAgain,
        onAlwaysSkip: onSkippedAlwaysSkip,
      );
      return;
    }
    showIgnoreProblemsSheet(
      context,
      problems: problems,
      skipped: skipped,
      sync: sync,
      finishedAt: finishedAt,
      onEditRules: onEditRules,
    );
  }
}

/// The folder-sync skipped-files list (sheet, side
/// panel): one row per skipped file with its reason and folder, then Try
/// again and "Always skip these files". A sync state never says "backed up".
Future<void> showSyncSkippedFilesSheet(
  BuildContext context, {
  required List<BackupPathIssue> skipped,
  required int skippedCount,
  required String subject,
  VoidCallback? onTryAgain,
  VoidCallback? onAlwaysSkip,
}) {
  return showToneSheet<void>(
    context,
    title: skippedFilesTitle(skippedCount),
    subtitle: syncSkippedFilesBody(subject),
    builder: (sheetContext) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ToneGroupCard(
          children: [
            for (final item in skipped)
              ToneListRow(
                title: _fileTitle(item.path),
                subtitle:
                    '${skippedReasonLabel(item.reason, sync: true)} · '
                    '${friendlyFolderPath(_fileParent(item.path))}',
                leading: ToneRowGlyph(skippedReasonIcon(item.reason)),
                showChevron: false,
                height: 76,
              ),
          ],
        ),
        const SizedBox(height: 18),
        ToneButton(
          label: 'Try again',
          icon: 'refresh-cw',
          height: 48,
          expand: true,
          onPressed: onTryAgain == null
              ? null
              : () {
                  Navigator.of(sheetContext).pop();
                  onTryAgain();
                },
        ),
        if (onAlwaysSkip != null) ...[
          const SizedBox(height: 16),
          _SkippedSheetLink(
            label: 'Always skip these files',
            onTap: () {
              Navigator.of(sheetContext).pop();
              onAlwaysSkip();
            },
          ),
        ],
        // Design the sheet is 506 px tall with a deep bottom margin, so
        // the list sits at the design's y instead of hugging the bottom.
        const SizedBox(height: 36),
      ],
    ),
  );
}

class _SkippedSheetLink extends StatelessWidget {
  const _SkippedSheetLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 13.5,
                height: 20 / 13.5,
                fontWeight: FontWeight.w600,
                color: context.mono.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Today, 10:24 · Your version was saved." for the problems sheet subtitle
String ignoreProblemsSubtitle(DateTime finishedAt, {required bool sync}) {
  final now = DateTime.now();
  final local = finishedAt.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  String clock() =>
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  final String when;
  if (day == today) {
    when = 'Today, ${clock()}';
  } else if (day == today.subtract(const Duration(days: 1))) {
    when = 'Yesterday, ${clock()}';
  } else {
    when =
        '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}, ${clock()}';
  }
  return sync
      ? '$when · The sync finished.'
      : '$when · Your version was saved.';
}

/// The run details sheet / side panel: Files skipped (when any), then one row
/// per ignore-file problem, then the Edit rules link.
Future<void> showIgnoreProblemsSheet(
  BuildContext context, {
  required List<IgnoreProblem> problems,
  List<BackupPathIssue> skipped = const [],
  required bool sync,
  DateTime? finishedAt,
  VoidCallback? onEditRules,
}) {
  return showToneSheet<void>(
    context,
    title: 'Completed with warnings',
    subtitle: finishedAt == null
        ? null
        : ignoreProblemsSubtitle(finishedAt, sync: sync),
    builder: (sheetContext) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (skipped.isNotEmpty) ...[
          const _GroupLabel('Files skipped'),
          ToneGroupCard(
            children: [
              for (final item in skipped)
                ToneListRow(
                  title: _fileTitle(item.path),
                  subtitle:
                      '${skippedReasonLabel(item.reason)} · '
                      '${friendlyFolderPath(_fileParent(item.path))}',
                  leading: ToneRowGlyph(skippedReasonIcon(item.reason)),
                  showChevron: false,
                  height: 64,
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        const _GroupLabel('Ignore files'),
        ToneGroupCard(
          children: [
            for (final problem in problems)
              ToneListRow(
                title: friendlyFolderPath(problem.title),
                subtitle: problem.subtitle,
                leading: const ToneRowGlyph('file-warning'),
                showChevron: false,
                height: 64,
              ),
          ],
        ),
        // ToneRowAction paints its label 8 px inside its own box, so the gap
        // under the card is 8 to land the link on the design's line.
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: ToneRowAction(
            label: 'Edit rules',
            onTap: onEditRules == null
                ? null
                : () {
                    Navigator.of(sheetContext).pop();
                    onEditRules();
                  },
          ),
        ),
        // The design's sheet ends 28 px under the Edit rules line; the row
        // action's own 8 px plus the scroll view's 16 px fall 4 px short.
        const SizedBox(height: 4),
      ],
    ),
  );
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    // ToneSectionLabel already carries the design's 8 px under the caps line;
    // padding it again pushed the card 8 px too low.
    return ToneSectionLabel(label);
  }
}

String _fileTitle(String path) {
  final friendly = friendlyFolderPath(path);
  final slash = friendly.lastIndexOf('/');
  return slash < 0 ? friendly : friendly.substring(slash + 1);
}

String _fileParent(String path) {
  final trimmed = path.trim();
  final slash = trimmed.lastIndexOf('/');
  return slash <= 0 ? trimmed : trimmed.substring(0, slash);
}
