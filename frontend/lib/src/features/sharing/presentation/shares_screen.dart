import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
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
import '../../../core/widgets/tone/tone_progress.dart';

class SharesScreen extends ConsumerStatefulWidget {
  const SharesScreen({super.key});

  @override
  ConsumerState<SharesScreen> createState() => _SharesScreenState();
}

class _SharesScreenState extends ConsumerState<SharesScreen> {
  final _link = TextEditingController();
  List<Map<String, dynamic>> _shares = const [];
  bool _busy = false;
  bool _loading = true;
  String? _loadError;
  String? _actionError;
  String? _busyShareId;
  final Set<String> _pendingRevokeIds = <String>{};

  @override
  void initState() {
    super.initState();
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

  /// The failure's text with the key file checked first: an
  /// 'Identity missing' failure re-probes the private file, and confirmed
  /// damage returns null so the banner shows instead of error text. Every
  /// other failure maps exactly as [sharingErrorMessage] does.
  Future<String?> _errorMessage(Object error) async {
    return sharingErrorMessage(error);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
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
      final message = await _errorMessage(error);
      if (mounted) setState(() => _loadError = message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
      final message = await _errorMessage(error);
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
      final message = await _errorMessage(error);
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
    final results = ref.read(jobResultsProvider.notifier);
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
        onCommit: () => _commitRevoke(service, results, id, share, index),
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
    JobResults results,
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
      final message = await _errorMessage(error);
      if (mounted) {
        setState(() => _actionError = message);
        return;
      }
      // The person read "Share revoked." and left.
      await results.report(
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
          SizedBox(height: wide ? 24 : 88),
        ],
      ),
    );
  }

  Widget _buildShareRow(Map<String, dynamic> share) {
    final brightness = Theme.of(context).brightness;
    final isOwner = share['owner'] == true;
    final state = shareStateOf(share);
    final open = state == ShareState.active || state == ShareState.unfinished;
    final shareId = share['id'];
    final busyThisRow = _busyShareId != null && _busyShareId == shareId;
    final Widget? trailing;
    if (!open) {
      trailing = null;
    } else if (busyThisRow) {
      trailing = ToneLoader(
        size: 18,
        color: ToneRole.device.accent(brightness),
        semanticLabel: 'Downloading',
      );
    } else if (isOwner) {
      trailing = ToneLink(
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
      trailing = ToneLink(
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
    return ToneListRow(
      title: share['file_path']?.toString().isNotEmpty == true
          ? share['file_path'].toString()
          : 'Shared version',
      subtitle: '${share['kind']} · ${state.label}',
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      trailing: trailing,
    );
  }
}
