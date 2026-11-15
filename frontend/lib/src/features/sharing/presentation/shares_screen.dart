import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../data/sharing_service.dart';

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

  @override
  void initState() {
    super.initState();
    _load();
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
    try {
      final shares = await ref.read(sharingServiceProvider).listShares();
      if (mounted) setState(() => _shares = shares);
    } on Object catch (error) {
      if (mounted) setState(() => _loadError = sharingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(String name, List<int> bytes) async {
    await FilePicker.saveFile(fileName: name, bytes: Uint8List.fromList(bytes));
  }

  Future<void> _decryptAccount(Map<String, dynamic> share) async {
    if (share['owner'] == true) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final service = ref.read(sharingServiceProvider);
      final wrapped = share['wrapped_key']?.toString() ?? '';
      final envelope = jsonDecode(wrapped) as Map<String, dynamic>;
      final key = await service.unwrapForRecipient(
        wrapped,
        envelope['sender'] as String,
      );
      final payload = utf8.decode(
        await service.downloadShare(share['id'] as String),
      );
      final clear = await service.decryptBytes(payload, key);
      await _save((share['file_path'] as String?) ?? 'shared-file', clear);
    } on Object catch (error) {
      if (mounted) setState(() => _actionError = sharingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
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
      if (mounted) setState(() => _actionError = sharingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(Map<String, dynamic> share) async {
    final id = share['id'] as String;
    final name = share['file_path']?.toString().isNotEmpty == true
        ? share['file_path'].toString()
        : 'this file';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Revoke this share?'),
        content: Text(
          'The link for $name will stop working immediately. The encrypted '
          'file stays on the server until it expires.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(sharingServiceProvider).revokeShare(id);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Share revoked.')));
      }
      await _load();
    } on Object catch (error) {
      if (mounted) setState(() => _actionError = sharingErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 640,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Shares',
            subtitle: 'Encrypted files shared by or with you.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _link,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Open a public share link',
            ),
          ),
          const SizedBox(height: 8),
          QuietPrimaryButton(
            label: 'Open link',
            busy: _busy,
            onPressed: _busy || _link.text.trim().isEmpty ? null : _openLink,
          ),
          if (_actionError != null) ...[
            const SizedBox(height: 12),
            Text(
              _actionError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          if (_loading)
            const _SharesSkeleton()
          else if (_loadError != null)
            QuietEmptyState(
              title: 'Could not load shares',
              body: _loadError!,
              action: QuietLink(label: 'Try again', onTap: _load),
            )
          else if (_shares.isEmpty)
            const QuietEmptyState(
              title: 'No shares yet',
              body: 'Files you share, or that others share with you, will appear here.',
            )
          else
            for (final share in _shares)
              QuietRow(
                title: share['file_path']?.toString().isNotEmpty == true
                    ? share['file_path'].toString()
                    : 'Shared snapshot',
                subtitle:
                    '${share['kind']} · ${share['revoked_at'] == null ? 'active' : 'revoked'}',
                trailing: share['owner'] == true
                    ? TextButton(
                        onPressed: _busy ? null : () => _revoke(share),
                        child: const Text('Revoke'),
                      )
                    : TextButton(
                        onPressed: _busy ? null : () => _decryptAccount(share),
                        child: const Text('Download'),
                      ),
              ),
        ],
      ),
    );
  }
}

class _SharesSkeleton extends StatelessWidget {
  const _SharesSkeleton();

  @override
  Widget build(BuildContext context) {
    final hair = context.quietHair;
    return Column(
      children: [
        for (var index = 0; index < 3; index++)
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: hair)),
            ),
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: hair,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: index.isEven ? 184 : 148,
                        height: 12,
                        decoration: BoxDecoration(
                          color: hair,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 116,
                        height: 10,
                        decoration: BoxDecoration(
                          color: hair,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
