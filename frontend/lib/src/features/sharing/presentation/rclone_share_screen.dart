import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_icon.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_pushed_header.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/data/connection_service.dart';
import '../../connections/domain/connection.dart';
import '../../snapshot_browser/presentation/tone_controls.dart';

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

  /// The name the file got when the typed one was taken.
  String? _savedAs;

  /// What the engine says when the link does not end at the chosen time.
  String _endNote = '';
  String? _error;

  /// A Google Drive link has no end date, so the page asks for none.
  bool get _linkNeverEnds =>
      _connections.any((c) => c.id == _connectionId && c.provider == 'google');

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
    if (!mounted || result.isEmpty) return;
    setState(() => _file = result.first);
  }

  Future<void> _share() async {
    if (_file == null || _connectionId == null || _path.text.trim().isEmpty) {
      setState(() => _error = 'Choose a file, connection and path.');
      return;
    }
    final days = int.tryParse(_expire.text.trim()) ?? 0;
    if (days < 1 && !_linkNeverEnds) {
      setState(() => _error = 'Enter at least 1 day.');
      return;
    }
    // A browser gives no path the engine could read the file from.
    final localPath = _file!.path;
    if (localPath == null) {
      setState(
        () =>
            _error = 'Public links can be made in the desktop and mobile apps.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _url = null;
      _savedAs = null;
      _endNote = '';
    });
    try {
      final connection = _connections.firstWhere((c) => c.id == _connectionId);
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectSelectedRepository(
            missingRepositoryMessage: 'Choose a backup first.',
          );
      await session.ffiRepository.registerRemoteFromLogin(connection.id);
      final path = _path.text.trim();
      final result = await session.ffiRepository.rclonePublicShareLink(
        remote: connection.id,
        path: path,
        localPath: localPath,
        expireSeconds: days * 86400,
      );
      if (!mounted) return;
      final savedPath = result['remote_path'] as String? ?? path;
      setState(() {
        _url = (result['url'] ?? '').toString();
        _savedAs = p.posix.basename(savedPath) == p.posix.basename(path)
            ? null
            : p.posix.basename(savedPath);
        _endNote = (result['note'] ?? '').toString();
      });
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
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return QuietPage(
      maxWidth: 1200,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'rclone public link',
            subtitle:
                'Anyone with the link can open this file.'
                '${wide ? ' ' : '\n'}It is not encrypted.',
            onBack: () => Navigator.of(context).maybePop(),
            wideTitleSize: 32,
          ),
          SizedBox(height: wide ? 33 : 25),
          LayoutBuilder(
            builder: (context, constraints) {
              final form = _buildForm();
              if (constraints.maxWidth < 1000) {
                return Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: form,
                  ),
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 600, child: form),
                  const SizedBox(width: 40),
                  const Expanded(child: _RcloneInfoCard(height: 684)),
                ],
              );
            },
          ),
          SizedBox(height: wide ? 24 : 88),
        ],
      ),
    );
  }

  Widget _buildForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneListRow(
              title: _file?.name ?? 'Choose file',
              leading: ToneIcon(
                'file',
                size: 28,
                role: ToneRole.device,
                color: context.mono.ink,
              ),
              trailing: const ToneRowChevron(),
              onTap: _busy ? null : _pick,
            ),
          ],
        ),
        const SizedBox(height: 16),
        AbsorbPointer(
          absorbing: _busy,
          child: ToneSelectField<String>(
            label: 'Destination connection',
            value: _connectionId,
            options: [
              for (final connection in _connections)
                ToneSelectOption(
                  value: connection.id,
                  label: connection.displayName,
                ),
            ],
            onChanged: (value) {
              if (_busy) return;
              setState(() => _connectionId = value);
            },
          ),
        ),
        const SizedBox(height: 16),
        ToneField(
          controller: _path,
          label: 'Destination path',
          readOnly: _busy,
        ),
        const SizedBox(height: 16),
        if (_linkNeverEnds)
          const ToneNote(
            'Google Drive links have no end date. To end one, stop sharing the '
            'file in Google Drive or delete it there.',
          )
        else
          ToneField(
            controller: _expire,
            label: 'Expires in days',
            keyboardType: TextInputType.number,
            readOnly: _busy,
          ),
        SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 30 : 20),
        ToneButton(
          label: 'Create link',
          onPressed: _busy ? null : _share,
          loading: _busy,
          expand: true,
        ),
        if (_error != null) ...[
          SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 24 : 16),
          ToneErrorNote(_error!, size: 13),
        ],
        if (_url != null) ...[
          SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 24 : 16),
          ToneLinkBox(url: _url!),
          if (_savedAs != null) ...[
            const SizedBox(height: 10),
            Text(
              'That name was taken. The file is saved as $_savedAs.',
              style: context.toneBody.copyWith(fontSize: 12.5),
            ),
          ],
          if (_endNote.isNotEmpty && !_linkNeverEnds) ...[
            const SizedBox(height: 10),
            ToneNote(_endNote),
          ],
        ],
      ],
    );
  }
}

class _RcloneInfoCard extends StatelessWidget {
  const _RcloneInfoCard({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final artWidth = (constraints.maxWidth - 80).clamp(180.0, 520.0);
          return Center(
            child: ToneIllustration(
              ToneIllustrationSubject.share,
              size: artWidth,
            ),
          );
        },
      ),
    );
  }
}
