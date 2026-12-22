import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../domain/sync_empty_side.dart';

/// Height of the grown file list: eight 48 px rows fit whole,
/// a longer list scrolls inside it instead of growing the sheet past the
/// screen.
const double _grownListHeight = 400;

/// The review sheet of an empty-side stop.
///
/// Shows the first five files with "Show all N files" growing the list into
/// a scrolling one with "Show fewer", and resolves true when the user
/// confirms. The engine names 200 files at most, so the grown list ends with
/// how many it leaves out. The count always comes from the review's exact [SyncEmptySideReview.count],
/// never from the capped list length.
Future<bool> showFolderSyncReviewSheet(
  BuildContext context, {
  required SyncEmptySideReview review,
  required String pairName,
}) {
  final copy = !review.deletes;
  final subtitle = syncReviewSheetSubtitle(
    copy: copy,
    pairName: pairName,
    count: review.count,
    reason: review.reason,
  );
  return showToneSheet<bool>(
    context,
    title: syncReviewSheetTitle(
      copy: copy,
      count: review.count,
      reason: review.reason,
    ),
    subtitle: subtitle,
    builder: (sheetContext) =>
        _ReviewSheetBody(review: review, subtitle: subtitle),
  ).then((result) => result ?? false);
}

class _ReviewSheetBody extends StatefulWidget {
  const _ReviewSheetBody({required this.review, required this.subtitle});

  final SyncEmptySideReview review;
  final String subtitle;

  @override
  State<_ReviewSheetBody> createState() => _ReviewSheetBodyState();
}

class _ReviewSheetBodyState extends State<_ReviewSheetBody> {
  bool _expanded = false;

  /// Set on the first tap that resolves the sheet: the route keeps its
  /// animation after the pop, so a second tap on Confirm (or Keep) must not
  /// pop the page behind the sheet, so one confirm starts one run.
  bool _resolved = false;

  void _resolve(bool result) {
    if (_resolved) return;
    _resolved = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    final files = _expanded ? review.files : review.files.take(5).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = MediaQuery.sizeOf(context).width >= toneSheetBreakpoint;
        final topGap = _topGap(context, constraints.maxWidth, wide);
        // The design's grown sheet keeps 54 px under the last button, the
        // five-file one 34; the shared sheet already adds 16.
        final bottomGap = wide ? 0.0 : (_expanded ? 38.0 : 18.0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The design's header gives the subtitle its own slot before the
            // list starts (160 px down on phones, 142 in the panel); the text
            // here wraps to fewer lines than the slot, so the list starts at
            // the design's y either way.
            if (topGap > 0) SizedBox(height: topGap),
            if (_expanded)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: _grownListHeight),
                child: SingleChildScrollView(
                  child: _ReviewFilesCard(
                    files: files,
                    left: review.count - files.length,
                  ),
                ),
              )
            else
              _ReviewFilesCard(files: files),
            // The design leaves 8 px above the link; the link's own 6 px
            // padding then lands its label on card end + 8.
            const SizedBox(height: 2),
            if (review.count > 5)
              SizedBox(
                width: double.infinity,
                child: ToneLink(
                  label: _expanded
                      ? 'Show fewer'
                      : 'Show all ${review.count} files',
                  color: ToneRole.device.accent(Theme.of(context).brightness),
                  centered: true,
                  onTap: () => setState(() => _expanded = !_expanded),
                ),
              ),
            const SizedBox(height: 10),
            ToneButton(
              label: review.deletes
                  ? 'Delete these files'
                  : review.reason.isEmpty
                  ? 'Copy them again'
                  : 'Copy them',
              kind: review.deletes
                  ? ToneButtonKind.danger
                  : ToneButtonKind.primary,
              height: 50,
              expand: true,
              onPressed: () => _resolve(true),
            ),
            const SizedBox(height: 8),
            ToneButton(
              label: review.deletes ? 'Keep them' : 'Keep stopped',
              kind: ToneButtonKind.quiet,
              height: 44,
              expand: true,
              onPressed: () => _resolve(false),
            ),
            if (bottomGap > 0) SizedBox(height: bottomGap),
          ],
        );
      },
    );
  }

  /// Extra height above the list so it starts where the design's sheet
  /// formula puts it: `sheet()` reserves `20 * (1 + len // 48)` subtitle
  /// lines on phones and `20 * (1 + len // 56)` in the panel, then +4 and
  /// the header's own gap. Measuring the wrapped text keeps the list on the
  /// design's y whatever the wrap does.
  double _topGap(BuildContext context, double width, bool wide) {
    final subtitle = widget.subtitle;
    final lines = 1 + subtitle.length ~/ (wide ? 56 : 48);
    final painter = TextPainter(
      text: TextSpan(text: subtitle, style: context.toneBody),
      textDirection: Directionality.of(context),
    )..layout(maxWidth: width);
    final headerTop = wide ? 62.0 : 64.0;
    final boardTop = headerTop + 20 * lines + 4 + (wide ? 16 : 12);
    final coreTop = wide ? 20.0 : 16.0;
    return math.max(0, boardTop - headerTop - painter.height - coreTop);
  }
}

/// The reviewed paths with their sizes: 48 px rows, mono path left, muted
/// size right.
class _ReviewFilesCard extends StatelessWidget {
  const _ReviewFilesCard({required this.files, this.left = 0});

  final List<SyncReviewFile> files;

  /// Files that [files] does not name.
  final int left;

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) {
      return Text(
        'Nothing to review.',
        style: context.toneBody.copyWith(fontSize: 13),
      );
    }
    return ToneGroupCard(
      children: [
        for (final file in files)
          SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      file.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 13,
                        height: 17 / 13,
                        color: context.mono.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 72,
                    child: Text(
                      TransferFormatters.formatBytes(file.size),
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 12,
                        height: 16 / 12,
                        color: context.mono.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (left > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Text(
              'and $left more ${left == 1 ? 'file' : 'files'}',
              style: context.toneBody.copyWith(fontSize: 13),
            ),
          ),
      ],
    );
  }
}
