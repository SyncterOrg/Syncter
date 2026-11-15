import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../data/sharing_service.dart';

class ShareFileScreen extends ConsumerStatefulWidget {
  const ShareFileScreen({
    super.key,
    this.initialName,
    this.initialBytes,
    this.snapshotId = '',
    this.filePath = '',
  });

  final String? initialName;
  final Uint8List? initialBytes;
  final String snapshotId;
  final String filePath;

  @override
  ConsumerState<ShareFileScreen> createState() => _ShareFileScreenState();
}

class _ShareFileScreenState extends ConsumerState<ShareFileScreen> {
  final _email = TextEditingController();
  final _days = TextEditingController(text: '7');
  String _kind = 'public';
  String? _fileName;
  Uint8List? _fileBytes;
  bool _busy = false;
  String? _result;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _days.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _fileName = widget.initialName;
    _fileBytes = widget.initialBytes;
  }

  Future<void> _pick() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty) {
      final file = result.first;
      setState(() {
        _fileName = file.name;
        _fileBytes = null;
      });
      final bytes = await file.readAsBytes();
      if (mounted) setState(() => _fileBytes = bytes);
    }
  }

  Future<void> _share() async {
    final bytes = _fileBytes;
    if (_fileName == null || bytes == null) {
      setState(() => _error = 'Choose a file.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final service = ref.read(sharingServiceProvider);
      if (bytes.isEmpty) throw const SharingException('File is empty.');
      final contentKey = await service.newContentKey();
      final encrypted = await service.encryptBytes(bytes, contentKey);
      var wrapped = '';
      if (_kind == 'account') {
        final recipient = await service.fetchRecipientKey(_email.text.trim());
        wrapped = await service.wrapForRecipient(contentKey, recipient);
      }
      final id = await service.createShare(
        kind: _kind,
        snapshotId: '',
        filePath: _fileName!,
        recipientEmail: _kind == 'account' ? _email.text.trim() : '',
        wrappedKey: wrapped,
        expiresAt: DateTime.now().add(
          Duration(days: int.tryParse(_days.text.trim()) ?? 7),
        ),
      );
      final payload = utf8.encode(encrypted);
      await service.uploadShare(id, payload);
      final link =
          '${service.sync.serverUrl}/api/v1/shares/$id/download'
          '#key=${base64UrlEncode(contentKey)}';
      setState(
        () => _result = _kind == 'public'
            ? link
            : 'Shared with ${_email.text.trim()}',
      );
    } on Object catch (error) {
      setState(
        () => _error = sharingErrorMessage(
          error,
          fallback: 'The file could not be shared. Check the connection and try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QuietHeader(
            title: 'Share a file',
            subtitle:
                'Encrypted before upload; the server sees ciphertext only.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          QuietRow(
            title: _fileName ?? 'Choose a file',
            subtitle: _fileName == null ? 'No file selected' : 'Ready',
            onTap: _busy ? null : _pick,
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Share with'),
            items: const [
              DropdownMenuItem(
                value: 'public',
                child: Text('Anyone with the link'),
              ),
              DropdownMenuItem(
                value: 'account',
                child: Text('Syncter account'),
              ),
            ],
            onChanged: _busy ? null : (value) => setState(() => _kind = value!),
          ),
          if (_kind == 'account') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: 'Recipient email'),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _days,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Expires in days'),
          ),
          const SizedBox(height: 20),
          QuietPrimaryButton(
            label: 'Create share',
            busy: _busy,
            onPressed: _busy ? null : _share,
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_result != null) ...[
            const SizedBox(height: 16),
            SelectableText(_result!),
          ],
        ],
      ),
    );
  }
}
