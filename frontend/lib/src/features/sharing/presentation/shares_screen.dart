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
  String? _error;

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
    setState(() => _busy = true);
    try {
      final shares = await ref.read(sharingServiceProvider).listShares();
      if (mounted) setState(() => _shares = shares);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(String name, List<int> bytes) async {
    await FilePicker.saveFile(fileName: name, bytes: Uint8List.fromList(bytes));
  }

  Future<void> _decryptAccount(Map<String, dynamic> share) async {
    if (share['owner'] == true) return;
    setState(() {
      _busy = true;
      _error = null;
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
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openLink() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(sharingServiceProvider)
          .importPublicLink(_link.text.trim());
      await _save(result.name, result.bytes);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(String id) async {
    setState(() => _busy = true);
    try {
      await ref.read(sharingServiceProvider).revokeShare(id);
      await _load();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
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
            decoration: const InputDecoration(
              labelText: 'Open a public share link',
            ),
          ),
          const SizedBox(height: 8),
          QuietPrimaryButton(
            label: 'Open link',
            busy: _busy,
            onPressed: _busy ? null : _openLink,
          ),
          const SizedBox(height: 20),
          if (_error != null) ...[
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 12),
          ],
          for (final share in _shares)
            QuietRow(
              title: share['file_path']?.toString().isNotEmpty == true
                  ? share['file_path'].toString()
                  : 'Shared snapshot',
              subtitle:
                  '${share['kind']} · ${share['revoked_at'] == null ? 'active' : 'revoked'}',
              trailing: share['owner'] == true
                  ? TextButton(
                      onPressed: _busy
                          ? null
                          : () => _revoke(share['id'] as String),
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
