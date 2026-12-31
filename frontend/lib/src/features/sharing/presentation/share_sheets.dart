import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/app_links.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../data/sharing_service.dart';

/// Who acts on a report: "Syncter", unless the server is somebody else's.
String _operator({required bool otherServer}) =>
    otherServer ? 'the people who run your server' : 'Syncter';

/// Shows the rules for shares, once for an account. True when the person agrees.
Future<bool> showShareTermsSheet(
  BuildContext context, {
  required bool otherServer,
}) async {
  final agreed = await showToneSheet<bool>(
    context,
    title: 'Before you share',
    builder: (sheetContext) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Share only files you have the right to share. Not allowed: '
          'viruses, scams, spam, threats, sexual content with children, and '
          'anything else that is against the law.',
          style: sheetContext.toneBody,
        ),
        const SizedBox(height: 10),
        Text(
          '${otherServer ? 'The people who run your server' : 'Syncter'} can '
          'stop the sharing of an account that breaks these rules.',
          style: sheetContext.toneBody,
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ToneLink(
            label: 'Read the Terms of use',
            onTap: () => unawaited(AppLinks.open(AppLinks.terms)),
          ),
        ),
        const SizedBox(height: 16),
        ToneButton(
          label: 'Agree and share',
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(true),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(false),
        ),
      ],
    ),
  );
  return agreed ?? false;
}

enum ShareAction { report, block }

/// The … menu of a file that [sender] shared.
Future<ShareAction?> showReceivedShareMenu(
  BuildContext context, {
  required String file,
  required String sender,
  required bool otherServer,
}) => showToneSheet<ShareAction>(
  context,
  title: file,
  subtitle: 'From $sender',
  builder: (sheetContext) => Column(
    children: [
      ToneListRow(
        title: 'Report',
        subtitle:
            'Tell ${_operator(otherServer: otherServer)} about a harmful or '
            'unwanted file',
        leading: const ToneRowGlyph('circle-alert'),
        trailingChevron: false,
        onTap: () => Navigator.of(sheetContext).pop(ShareAction.report),
      ),
      ToneListRow(
        title: 'Block $sender',
        subtitle: "Their files leave your list, and they can't send you more",
        leading: const ToneRowGlyph('x'),
        danger: true,
        trailingChevron: false,
        onTap: () => Navigator.of(sheetContext).pop(ShareAction.block),
      ),
    ],
  ),
);

typedef ShareReportAnswer = ({ShareReportReason reason, bool block});

/// Asks why the person reports a file, and whether to block [sender] too. A
/// public link names no sender, so there is nobody to block.
Future<ShareReportAnswer?> showShareReportSheet(
  BuildContext context, {
  required bool otherServer,
  String? sender,
}) => showToneSheet<ShareReportAnswer>(
  context,
  title: 'Report this file',
  subtitle: sender == null ? null : 'From $sender',
  builder: (_) => _ShareReportForm(sender: sender, otherServer: otherServer),
);

class _ShareReportForm extends StatefulWidget {
  const _ShareReportForm({required this.sender, required this.otherServer});

  final String? sender;
  final bool otherServer;

  @override
  State<_ShareReportForm> createState() => _ShareReportFormState();
}

class _ShareReportFormState extends State<_ShareReportForm> {
  ShareReportReason? _reason;
  late bool _block = widget.sender != null;

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            for (final option in ShareReportReason.values)
              ToneListRow(
                title: option.label,
                minHeight: 50,
                trailingChevron: false,
                toggled: option == reason,
                trailing: option == reason
                    ? QuietIcon(
                        'check',
                        size: 18,
                        color: ToneRole.device.accent(
                          Theme.of(context).brightness,
                        ),
                      )
                    : null,
                onTap: () => setState(() => _reason = option),
              ),
          ],
        ),
        if (widget.sender case final sender?) ...[
          const SizedBox(height: 12),
          ToneGroupCard(
            children: [
              ToneToggleRow(
                title: 'Block $sender too',
                value: _block,
                onChanged: (value) => setState(() => _block = value),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Text(
          "${widget.otherServer ? 'The people who run your server get' : 'Syncter gets'} "
          "the file's name, both email addresses and your reason. The file "
          'stays encrypted, so its content is not sent.',
          style: context.toneBody.copyWith(fontSize: 12.5),
        ),
        const SizedBox(height: 16),
        ToneButton(
          label: 'Send report',
          expand: true,
          onPressed: reason == null
              ? null
              : () =>
                    Navigator.of(context).pop((reason: reason, block: _block)),
        ),
      ],
    );
  }
}

/// Lists the people this account blocked. Returns the one to unblock.
Future<BlockedPerson?> showBlockedPeopleSheet(
  BuildContext context,
  List<BlockedPerson> people,
) => showToneSheet<BlockedPerson>(
  context,
  title: 'Blocked people',
  subtitle: "You don't see the files they share with you.",
  builder: (sheetContext) => ToneGroupCard(
    children: [
      for (final person in people)
        ToneListRow(
          title: person.email,
          trailing: ToneLink(
            label: 'Unblock',
            semanticLabel: 'Unblock ${person.email}',
            color: ToneRole.device.accent(Theme.of(sheetContext).brightness),
            onTap: () => Navigator.of(sheetContext).pop(person),
          ),
        ),
    ],
  ),
);
