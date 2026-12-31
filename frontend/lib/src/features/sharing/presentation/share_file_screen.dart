import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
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
import '../../account/application/account_status_provider.dart';
import '../../account/presentation/account_flow.dart';
import '../../account/presentation/sign_in_screen.dart';
import '../../snapshot_browser/presentation/tone_controls.dart';
import '../data/sharing_service.dart';
import 'share_sheets.dart';

class ShareFileScreen extends ConsumerStatefulWidget {
  const ShareFileScreen({super.key, this.initialName, this.initialPath});

  final String? initialName;

  /// Where the file is on this device.
  final String? initialPath;

  @override
  ConsumerState<ShareFileScreen> createState() => _ShareFileScreenState();
}

class _ShareFileScreenState extends ConsumerState<ShareFileScreen> {
  final _email = TextEditingController();
  int _days = 7;
  bool? _signedIn;
  String _kind = 'public';
  String? _fileName;
  ShareSource? _file;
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
    final path = widget.initialPath;
    if (path != null) {
      _file = (name: widget.initialName ?? '', path: path, bytes: null);
    }
    _checkSignIn();
  }

  /// Sharing goes through the sync account; say so before the form, not
  /// after it has been filled in.
  Future<void> _checkSignIn() async {
    var signedIn = false;
    try {
      ref.invalidate(engineAccountStatusProvider);
      signedIn = (await ref.read(engineAccountStatusProvider.future)).signedIn;
    } catch (_) {
      signedIn = false;
    }
    if (mounted) setState(() => _signedIn = signedIn);
  }

  Future<void> _signIn() async {
    // Root navigator: the sign-in covers the tabs and ends back here.
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(accountFlowRoute((_) => const SignInScreen()));
    if (!mounted) return;
    await _checkSignIn();
  }

  Future<void> _pick() async {
    final result = await FilePicker.pickFiles();
    if (!mounted || result.isEmpty) return;
    final file = result.first;
    setState(() {
      _fileName = file.name;
      _file = null;
      _error = null;
    });
    // Only a browser has no path to read the file from later.
    final path = kIsWeb ? null : file.path;
    final bytes = path == null ? await file.readAsBytes() : null;
    if (!mounted) return;
    setState(() => _file = (name: file.name, path: path, bytes: bytes));
  }

  Future<void> _share() async {
    final file = _file;
    if (file == null) {
      setState(() => _error = 'Choose a file.');
      return;
    }
    final recipientEmail = _kind == 'account' ? _email.text.trim() : null;
    if (recipientEmail != null && recipientEmail.isEmpty) {
      setState(() => _error = "Enter the other person's email address.");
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
      Future<String?> share() => service.shareFile(
        file,
        recipientEmail: recipientEmail,
        expiresAt: DateTime.now().add(Duration(days: _days)),
      );
      String? link;
      try {
        link = await share();
      } on SharingException catch (error) {
        if (!error.needsTerms || !mounted) rethrow;
        if (!await showShareTermsSheet(
          context,
          otherServer: service.otherServer,
        )) {
          return;
        }
        await service.acceptTerms();
        link = await share();
      }
      if (!mounted) return;
      setState(() {
        _resultKind = recipientEmail == null ? 'public' : 'account';
        _sharedEmail = recipientEmail;
        _result = link ?? 'Shared with $recipientEmail';
      });
    } on Object catch (error) {
      if (!mounted) return;
      final message = sharingErrorMessage(
        error,
        fallback:
            'The file could not be shared. Check the connection and try again.',
      );
      if (mounted) setState(() => _error = message);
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
            subtitle:
                'Encrypted on this device before upload.\n'
                "The server sees only the file's name.",
            onBack: () => Navigator.of(context).maybePop(),
            wideTitleSize: 32,
          ),
          if (_signedIn == false) ...[
            SizedBox(height: screenWidth >= 760 ? 136 : 25),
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
            SizedBox(height: screenWidth >= 760 ? 27 : 25),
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
                    // Design sets the art card 6 px below the form.
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: _ShareInfoCard(height: 660),
                      ),
                    ),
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
        AbsorbPointer(
          absorbing: _busy,
          child: ToneSelectField<String>(
            label: 'Share with',
            value: _kind,
            options: const [
              ToneSelectOption(value: 'public', label: 'Anyone with the link'),
              ToneSelectOption(value: 'account', label: 'Syncter account'),
            ],
            onChanged: (value) {
              if (_busy) return;
              setState(() => _kind = value ?? 'public');
            },
          ),
        ),
        if (_kind == 'account') ...[
          const SizedBox(height: 16),
          ToneField(
            controller: _email,
            label: 'Recipient email',
            hint: 'name@example.com',
            readOnly: _busy,
            keyboardType: TextInputType.emailAddress,
          ),
        ],
        const SizedBox(height: 16),
        AbsorbPointer(
          absorbing: _busy,
          child: ToneSelectField<int>(
            label: 'Link expires',
            value: _days,
            options: const [
              ToneSelectOption(value: 1, label: 'In 1 day'),
              ToneSelectOption(value: 7, label: 'In 7 days'),
              ToneSelectOption(value: 30, label: 'In 30 days'),
            ],
            onChanged: (value) {
              if (_busy) return;
              setState(() => _days = value ?? 7);
            },
          ),
        ),
        SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 30 : 20),
        ToneButton(
          label: 'Create share',
          onPressed: _busy ? null : _share,
          loading: _busy,
          expand: true,
        ),
        // Any other failure keeps its own text.
        if (_error != null) ...[
          SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 24 : 16),
          ToneErrorNote(_error!, size: 13),
        ],
        if (_result != null) ...[
          SizedBox(height: MediaQuery.sizeOf(context).width >= 760 ? 24 : 16),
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
          else ...[
            ToneLinkBox(url: _result!),
            const SizedBox(height: 10),
            Text(
              'The other person needs Syncter to open this link. '
              'They paste it under Shares.',
              style: context.toneBody.copyWith(fontSize: 12.5),
            ),
          ],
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
