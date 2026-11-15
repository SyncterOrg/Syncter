import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';

class RcloneShareScreen extends ConsumerStatefulWidget {
  const RcloneShareScreen({super.key});

  @override
  ConsumerState<RcloneShareScreen> createState() => _RcloneShareScreenState();
}

class _RcloneShareScreenState extends ConsumerState<RcloneShareScreen> {
  final _path = TextEditingController();
  final _expire = TextEditingController(text: '7');
  List<Connection> _connections = const [];
  String? _connectionId;
  PlatformFile? _file;
  bool _busy = false;
  String? _url;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _path.dispose();
    _expire.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final connections = await ref
          .read(connectionServiceProvider)
          .getAllConnections();
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _connectionId = connections.isEmpty ? null : connections.first.id;
      });
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = uiErrorMessage(
            error,
            fallback:
                'Your saved connections could not be loaded. Check the '
                'connection and try again.',
          ),
        );
      }
    }
  }

  Future<void> _pick() async {
    final result = await FilePicker.pickFiles();
    if (result.isNotEmpty) setState(() => _file = result.first);
  }

  Future<void> _share() async {
    if (_file == null || _connectionId == null || _path.text.trim().isEmpty) {
      setState(() => _error = 'Choose a file, connection and path.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _url = null;
    });
    try {
      final connection = _connections.firstWhere((c) => c.id == _connectionId);
      final decoded = jsonDecode(connection.rcloneConfig);
      if (decoded is! Map) throw const FormatException('Invalid rclone config');
      final config = <String, String>{};
      decoded.forEach(
        (key, value) => config[key.toString()] = value.toString(),
      );
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage: 'Select a repository first.',
          );
      await session.ffiRepository.registerRemote(connection.id, config);
      final bytes = await _file!.readAsBytes();
      final localPath = await writeShareTempFile(bytes, _file!.name);
      final days = int.tryParse(_expire.text.trim()) ?? 7;
      final result = await session.ffiRepository.rclonePublicShareLink(
        remote: connection.id,
        path: _path.text.trim(),
        localPath: localPath,
        expireSeconds: days * 86400,
      );
      if (!mounted) return;
      setState(() => _url = (result['url'] ?? '').toString());
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = uiErrorMessage(
            error,
            fallback: 'The public link could not be created. Check the connection and try again.',
          ),
        );
      }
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
            title: 'rclone public link',
            subtitle:
                'Upload an encrypted file and create a backend public link.',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 20),
          QuietRow(
            title: _file?.name ?? 'Choose file',
            onTap: _busy ? null : _pick,
          ),
          DropdownButtonFormField<String>(
            initialValue: _connectionId,
            decoration: const InputDecoration(
              labelText: 'Destination connection',
            ),
            items: [
              for (final connection in _connections)
                DropdownMenuItem(
                  value: connection.id,
                  child: Text(connection.displayName),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _connectionId = value),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _path,
            decoration: const InputDecoration(labelText: 'Destination path'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _expire,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Expires in days'),
          ),
          const SizedBox(height: 20),
          QuietPrimaryButton(
            label: 'Create link',
            busy: _busy,
            onPressed: _busy ? null : _share,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_url != null) ...[
            const SizedBox(height: 12),
            SelectableText(_url!),
          ],
        ],
      ),
    );
  }
}
