import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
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
import '../../auth/presentation/login_screen.dart';
import '../../snapshot_browser/presentation/tone_controls.dart';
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
  String? _resultKind;
  String? _sharedEmail;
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
      _resultKind = null;
      _sharedEmail = null;
    });
    try {
      final service = ref.read(sharingServiceProvider);
      if (bytes.isEmpty) throw const SharingException('File is empty.');
      final contentKey = await service.newContentKey();
      final encrypted = await service.encryptBytes(bytes, contentKey);
      var wrapped = '';
      final recipientEmail = _email.text.trim();
      if (_kind == 'account') {
        final recipient = await service.fetchRecipientKey(recipientEmail);
        wrapped = await service.wrapForRecipient(contentKey, recipient);
      }
      final id = await service.createShare(
        kind: _kind,
        snapshotId: '',
        filePath: _fileName!,
        recipientEmail: _kind == 'account' ? recipientEmail : '',
        wrappedKey: wrapped,
        expiresAt: DateTime.now().add(Duration(days: _days)),
      );
      final payload = utf8.encode(encrypted);
      await service.uploadShare(id, payload);
      final link =
          '${service.sync.serverUrl}/api/v1/shares/$id/download'
          '#key=${base64UrlEncode(contentKey)}';
      if (!mounted) return;
      setState(() {
        _resultKind = _kind;
        _sharedEmail = _kind == 'account' ? recipientEmail : null;
        _result = _kind == 'public'
            ? link
            : 'Shared with ${_email.text.trim()}';
      });
    } on Object catch (error) {
      if (!mounted) return;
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
    final screenWidth = MediaQuery.sizeOf(context).width;
    return QuietPage(
      maxWidth: 1200,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TonePushedHeader(
            title: 'Share a file',
            subtitle: "Encrypted on this device before upload. The server can't read it.",
            onBack: () => Navigator.of(context).maybePop(),
          ),
          if (_signedIn == false) ...[
            SizedBox(height: screenWidth >= 760 ? 60 : 24),
            ToneEmptyState(
              subject: ToneIllustrationSubject.signin,
              title: 'Sign in to share',
              body:
                  'Share links go through your Syncter sync account. '
                  "Backups and recovery don't need one.",
              actionLabel: 'Sign in to sync',
              onAction: _signIn,
              maxArtWidth: screenWidth >= 760 ? 320 : 220,
            ),
          ] else ...[
            const SizedBox(height: 16),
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
                    Expanded(child: _ShareInfoCard(height: 660)),
                  ],
                );
              },
            ),
          ],
          SizedBox(height: screenWidth >= 760 ? 24 : 88),
        ],
      ),
    );
  }

  Widget _buildForm() {
    final sharedRow = _resultKind == 'account' && _result != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            ToneListRow(
              title: _fileName ?? 'Choose a file',
              subtitle: _fileName == null ? 'No file selected' : 'Ready',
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
        ToneSelectField<String>(
          label: 'Share with',
          value: _kind,
          options: const [
            ToneSelectOption(value: 'public', label: 'Anyone with the link'),
            ToneSelectOption(value: 'account', label: 'Syncter account'),
          ],
          onChanged: _busy
              ? null
              : (value) => setState(() => _kind = value ?? 'public'),
        ),
        if (_kind == 'account') ...[
          const SizedBox(height: 16),
          ToneField(
            controller: _email,
            label: 'Recipient email',
            hint: 'name@example.com',
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
          ),
        ],
        const SizedBox(height: 16),
        ToneSelectField<int>(
          label: 'Link expires',
          value: _days,
          options: const [
            ToneSelectOption(value: 1, label: 'In 1 day'),
            ToneSelectOption(value: 7, label: 'In 7 days'),
            ToneSelectOption(value: 30, label: 'In 30 days'),
          ],
          onChanged: _busy
              ? null
              : (value) => setState(() => _days = value ?? 7),
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Create share',
          onPressed: _busy ? null : _share,
          loading: _busy,
          expand: true,
        ),
        if (_error != null) ...[
          const SizedBox(height: 16),
          ToneErrorNote(_error!),
        ],
        if (_result != null) ...[
          const SizedBox(height: 16),
          if (sharedRow)
            ToneGroupCard(
              children: [
                ToneListRow(
                  title: 'Shared',
                  subtitle: 'With ${_sharedEmail ?? _email.text.trim()}',
                  titleWeight: FontWeight.w600,
                  leading: const ToneTile(
                    icon: 'check',
                    role: ToneRole.green,
                    size: 40,
                  ),
                ),
              ],
            )
          else
            ToneLinkBox(url: _result!),
        ],
      ],
    );
  }
}

class _ShareInfoCard extends StatelessWidget {
  const _ShareInfoCard({required this.height});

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
