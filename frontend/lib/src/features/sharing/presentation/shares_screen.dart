import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_links.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/application/job_results.dart';
import '../data/sharing_service.dart';
import 'share_sheets.dart';
import '../../../core/widgets/tone/tone_progress.dart';

class SharesScreen extends ConsumerStatefulWidget {
  const SharesScreen({super.key});

  @override
  ConsumerState<SharesScreen> createState() => _SharesScreenState();
}

class _SharesScreenState extends ConsumerState<SharesScreen> {
  final _link = TextEditingController();
  List<Map<String, dynamic>> _shares = const [];
  List<BlockedPerson> _blocked = const [];
  bool _busy = false;
  bool _loading = true;
  String? _loadError;
  String? _actionError;
  String? _busyShareId;
  final Set<String> _pendingRevokeIds = <String>{};
  late final JobResults _results;

  @override
  void initState() {
    super.initState();
    _results = ref.read(jobResultsProvider.notifier);
    unawaited(_publishKey());
    _load();
  }

  /// Lets others share with this device too: each device has a sharing key
  /// of its own.
  Future<void> _publishKey() async {
    try {
      await ref.read(sharingServiceProvider).publishIdentity();
    } on Object catch (error) {
      debugPrint('[Shares] key not published: ${error.runtimeType}');
    }
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    unawaited(_loadBlocked());
    try {
      final shares = await ref.read(sharingServiceProvider).listShares();
      if (mounted) {
        setState(() {
          // A revoke waiting on its Undo window has already left the UI; a
          // reload (for example from another revoke committing) must not
          // bring it back before its own API call runs.
          _shares = [
            for (final share in shares)
              if (!_pendingRevokeIds.contains(share['id'])) share,
          ];
        });
      }
    } on Object catch (error) {
      final message = sharingErrorMessage(error);
      if (mounted) setState(() => _loadError = message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// The list works without it: only the way to unblock somebody is missing.
  Future<void> _loadBlocked() async {
    try {
      final people = await ref.read(sharingServiceProvider).blockedPeople();
      if (mounted) setState(() => _blocked = people);
    } on Object catch (error) {
      debugPrint('[Shares] blocked people not listed: ${error.runtimeType}');
    }
  }

  Future<void> _openMenu(Map<String, dynamic> share) async {
    final service = ref.read(sharingServiceProvider);
    final id = share['id'] as String;
    final sender = _senderOf(share);
    final action = await showReceivedShareMenu(
      context,
      file: _titleOf(share),
      sender: sender,
      otherServer: service.otherServer,
    );
    if (!mounted) return;
    switch (action) {
      case ShareAction.report:
        await _report(service, () => id, sender: sender);
      case ShareAction.block:
        await _change(
          () => _block(service, id, sender),
          failed: 'Could not block $sender',
        );
      case null:
    }
  }

  /// Reports the share with the ID that [shareId] finds.
  Future<void> _report(
    SharingService service,
    String Function() shareId, {
    String? sender,
  }) async {
    final answer = await showShareReportSheet(
      context,
      sender: sender,
      otherServer: service.otherServer,
    );
    if (answer == null || !mounted) return;
    await _change(() async {
      final id = shareId();
      await service.reportShare(id, answer.reason);
      if (answer.block) {
        return _block(service, id, sender!, before: 'Report sent. ');
      }
      if (mounted) {
        showToneToast(
          context,
          message: 'Report sent.',
          type: ToneToastType.success,
        );
      }
    }, failed: 'Could not report or block');
  }

  Future<void> _block(
    SharingService service,
    String id,
    String sender, {
    String before = '',
  }) async {
    final person = await service.blockSender(id);
    if (!mounted) return;
    showToneToast(
      context,
      message: '${before}Blocked $sender.',
      type: ToneToastType.success,
      actionLabel: 'Undo',
      onAction: () => _change(
        () => service.unblock(person),
        failed: 'Could not unblock $sender',
      ),
    );
  }

  Future<void> _showBlocked() async {
    final service = ref.read(sharingServiceProvider);
    final person = await showBlockedPeopleSheet(context, _blocked);
    if (person == null) return;
    await _change(
      () => service.unblock(person.id),
      failed: 'Could not unblock ${person.email}',
    );
  }

  /// Runs one change on the server, then reads the list again. An Undo can
  /// come after the person left the screen, and [failed] tells them there.
  Future<void> _change(
    Future<void> Function() change, {
    required String failed,
  }) async {
    if (mounted) setState(() => _actionError = null);
    try {
      await change();
      if (mounted) await _load();
    } on Object catch (error) {
      debugPrint('[Shares] change failed: ${error.runtimeType}');
      if (mounted) {
        setState(() => _actionError = sharingErrorMessage(error));
        return;
      }
      await _results.report(
        message: failed,
        sub: 'Open Shares and try again.',
        type: ToneToastType.error,
      );
    }
  }

  Future<void> _reportLink() async {
    final link = _link.text.trim();
    final service = ref.read(sharingServiceProvider);
    if (!await service.signedIn()) {
      if (mounted) {
        setState(
          () => _actionError =
              'Sign in to report a link, or write to $supportEmail.',
        );
      }
      return;
    }
    if (mounted) await _report(service, () => service.shareIdOfLink(link));
  }

  Future<void> _save(String name, Uint8List bytes) async {
    await FilePicker.saveFile(fileName: name, bytes: bytes);
  }

  Future<void> _decryptAccount(Map<String, dynamic> share) async {
    if (share['owner'] == true) return;
    setState(() {
      _busy = true;
      _busyShareId = share['id'] as String?;
      _actionError = null;
    });
    try {
      final opened = await ref
          .read(sharingServiceProvider)
          .openAccountShare(share);
      await _save(opened.name, opened.bytes);
    } on Object catch (error) {
      final message = sharingErrorMessage(error);
      if (mounted) setState(() => _actionError = message);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyShareId = null;
        });
      }
    }
  }

  Future<void> _openLink() async {
    final link = _link.text.trim();
    if (link.isEmpty) {
      setState(() => _actionError = 'Enter a share link.');
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final result = await ref
          .read(sharingServiceProvider)
          .importPublicLink(link);
      await _save(result.name, result.bytes);
    } on Object catch (error) {
      final message = sharingErrorMessage(error);
      if (mounted) setState(() => _actionError = message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The row leaves the list at once, and the revoke call runs only when
  /// the undo toast expires. Undo puts the row back and never calls the API.
  Future<void> _revoke(Map<String, dynamic> share) async {
    final id = share['id'] as String;
    final index = _shares.indexWhere((item) => item['id'] == id);
    if (index < 0) return;
    final service = ref.read(sharingServiceProvider);
    _pendingRevokeIds.add(id);
    setState(() {
      _shares = [..._shares]..removeAt(index);
      _actionError = null;
    });
    unawaited(
      showUndoToast(
        context,
        message: 'Share revoked.',
        icon: 'trash',
        onCommit: () => _commitRevoke(service, id, share, index),
        onUndo: () => _restoreShare(share, index),
        duration: const Duration(seconds: 5),
      ),
    );
  }

  void _restoreShare(Map<String, dynamic> share, int index) {
    final id = share['id'];
    _pendingRevokeIds.remove(id);
    if (!mounted) return;
    if (_shares.any((item) => item['id'] == id)) return;
    setState(() {
      final next = [..._shares];
      final insertAt = index < 0
          ? 0
          : (index > next.length ? next.length : index);
      next.insert(insertAt, share);
      _shares = next;
    });
  }

  Future<void> _commitRevoke(
    SharingService service,
    String id,
    Map<String, dynamic> share,
    int index,
  ) async {
    try {
      await service.revokeShare(id);
      _pendingRevokeIds.remove(id);
      if (mounted) await _load();
    } on Object catch (error) {
      _restoreShare(share, index);
      final message = sharingErrorMessage(error);
      if (mounted) {
        setState(() => _actionError = message);
        return;
      }
      // The person read "Share revoked." and left.
      await _results.report(
        message: 'Could not revoke the share',
        sub: 'It still works. Try again.',
        type: ToneToastType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final field = ToneField(
      controller: _link,
      label: 'Open a public share link',
      readOnly: _busy,
      onChanged: (_) => setState(() {}),
    );
    final openButton = ToneButton(
      label: 'Open link',
      onPressed: _busy ? null : _openLink,
      loading: _busy,
      height: MediaQuery.sizeOf(context).width >= 760 ? 52 : 50,
      expand: true,
    );

    return QuietPage(
      maxWidth: 1200,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Shares',
            subtitle: 'Encrypted files shared by or with you.',
            onBack: () => Navigator.of(context).maybePop(),
            wideTitleSize: 32,
          ),
          SizedBox(height: wide ? 27 : 21),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: field),
                const SizedBox(width: 20),
                SizedBox(width: 200, child: openButton),
              ],
            )
          else ...[
            field,
            const SizedBox(height: 12),
            openButton,
          ],
          if (_link.text.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: ToneLink(
                label: 'Report this link',
                onTap: _busy ? null : () => unawaited(_reportLink()),
              ),
            ),
          ],
          // Any other failure keeps its own text.
          if (_actionError != null) ...[
            SizedBox(height: wide ? 16 : 12),
            ToneErrorNote(_actionError!, size: 13),
            // Design starts the list 19 px under the note's top line;
            // ToneErrorNote draws 3 px shorter than the design's 18 px line.
            SizedBox(height: wide ? 19 : 12),
          ] else
            SizedBox(height: wide ? 40 : 20),
          if (_loading)
            ToneSkeleton(rows: wide ? 4 : 3, rowHeight: wide ? 72 : 64)
          else if (_loadError != null)
            Padding(
              padding: EdgeInsets.only(top: wide ? 10 : 0),
              child: ToneEmptyState(
                subject: ToneIllustrationSubject.error,
                title: 'Could not load shares',
                body: _loadError!,
                actionLabel: 'Try again',
                onAction: _load,
                maxArtWidth: wide ? 320 : 220,
              ),
            )
          else if (_shares.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: wide ? 10 : 0),
              child: ToneEmptyState(
                subject: ToneIllustrationSubject.share,
                title: 'No shares yet',
                body: 'Files you share, or that others share with you, will appear here.',
                maxArtWidth: wide ? 320 : 220,
              ),
            )
          else
            ToneGroupCard(
              children: [for (final share in _shares) _buildShareRow(share)],
            ),
          if (!_loading && _blocked.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: ToneLink(
                label: 'Blocked people',
                onTap: () => unawaited(_showBlocked()),
              ),
            ),
          ],
          SizedBox(height: wide ? 24 : 88),
        ],
      ),
    );
  }

  static String _titleOf(Map<String, dynamic> share) {
    final name = '${share['file_path'] ?? ''}';
    return name.isEmpty ? 'Shared version' : name;
  }

  static String _senderOf(Map<String, dynamic> share) =>
      '${share['owner_email'] ?? 'somebody'}';

  Widget _buildShareRow(Map<String, dynamic> share) {
    final brightness = Theme.of(context).brightness;
    final isOwner = share['owner'] == true;
    final state = shareStateOf(share);
    final open = state == ShareState.active || state == ShareState.unfinished;
    final shareId = share['id'];
    final busyThisRow = _busyShareId != null && _busyShareId == shareId;
    final Widget? action;
    if (!open) {
      action = null;
    } else if (busyThisRow) {
      action = ToneLoader(
        size: 18,
        color: ToneRole.device.accent(brightness),
        semanticLabel: 'Downloading',
      );
    } else if (isOwner) {
      action = ToneLink(
        label: 'Revoke',
        color: ToneRole.rose.accent(brightness),
        fontSize: 13.5,
        padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 6),
        onTap: () {
          if (_busy) return;
          _revoke(share);
        },
      );
    } else {
      action = ToneLink(
        label: 'Download',
        color: ToneRole.device.accent(brightness),
        fontSize: 13.5,
        padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 6),
        onTap: () {
          if (_busy) return;
          _decryptAccount(share);
        },
      );
    }
    final person = !isOwner
        ? 'From ${_senderOf(share)}'
        : share['kind'] == 'account'
        ? 'To ${share['recipient_email']}'
        : 'Anyone with the link';
    return ToneListRow(
      title: _titleOf(share),
      subtitle: [
        person,
        if (state != ShareState.active) state.label,
      ].join(' · '),
      padding: EdgeInsets.fromLTRB(20, 11, isOwner ? 20 : 12, 11),
      trailing: isOwner
          ? action
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (action != null) ...[action, const SizedBox(width: 10)],
                ToneIconButton(
                  icon: 'ellipsis',
                  tooltip: 'More',
                  semanticLabel: 'More for ${_titleOf(share)}',
                  onPressed: () => unawaited(_openMenu(share)),
                ),
              ],
            ),
    );
  }
}
