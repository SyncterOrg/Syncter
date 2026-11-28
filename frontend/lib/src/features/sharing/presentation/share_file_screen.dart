import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../auth/presentation/login_screen.dart';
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
  int _days = 7;
  bool? _signedIn;
  String _kind = 'public';
  String? _fileName;
  Uint8List? _fileBytes;
  bool _busy = false;
  String? _result;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _fileName = widget.initialName;
    _fileBytes = widget.initialBytes;
    _checkSignIn();
  }

  /// Sharing goes through the sync account; say so before the form, not
  /// after it has been filled in.
  Future<void> _checkSignIn() async {
    String? token;
    try {
      token = await ref.read(sharingServiceProvider).sync.getAuthToken();
    } catch (_) {
      token = null;
    }
    if (mounted) setState(() => _signedIn = token != null && token.isNotEmpty);
  }

  Future<void> _signIn() async {
    // Root navigator: after signing in the login flow pops back to the
    // root, which lands here again instead of resetting the tab.
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: (_) => const LoginScreen()));
    await _checkSignIn();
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
        expiresAt: DateTime.now().add(Duration(days: _days)),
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
                "Encrypted on this device before upload. The server can't "
                'read it.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 24),
          if (_signedIn == false) ...[
            QuietEmptyState(
              title: 'Sign in to share',
              body:
                  'Share links go through your Syncter sync account. '
                  "Backups and recovery don't need one.",
              action: QuietPrimaryButton(
                label: 'Sign in to sync',
                onPressed: _signIn,
              ),
            ),
          ] else ...[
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
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _kind = value!),
            ),
            if (_kind == 'account') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _email,
                decoration: const InputDecoration(labelText: 'Recipient email'),
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _days,
              decoration: const InputDecoration(labelText: 'Link expires'),
              items: const [
                DropdownMenuItem(value: 1, child: Text('In 1 day')),
                DropdownMenuItem(value: 7, child: Text('In 7 days')),
                DropdownMenuItem(value: 30, child: Text('In 30 days')),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _days = value ?? 7),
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
        ],
      ),
    );
  }
}
