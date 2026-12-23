import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_links.dart';
import '../../../core/oauth/oauth_constants.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_select_field.dart';
import '../../../core/widgets/tone/tone_text.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';

/// Microsoft takes a public client, which has no secret.
bool ownStorageAppNeedsSecret(String provider) => provider != 'onedrive';

/// Whether an own app can sign in here. Microsoft refuses one from a web page.
bool ownStorageAppWorksHere(String provider) =>
    !kIsWeb || provider != 'onedrive';

/// The addresses a person enters in their own app at the provider, so that the
/// sign-in comes back to Syncter. Google needs none for a "Desktop app", which
/// only the web app cannot use.
List<String> ownStorageAppRedirects(String provider) {
  if (!kIsWeb && provider == 'google') return const [];
  String local(int? port) => Uri(
    scheme: 'http',
    host: OAuthConstants.localhostCallbackHost,
    port: port,
    path: OAuthConstants.localhostCallbackPath,
  ).toString();
  return [
    if (kIsWeb) OAuthConstants.webRedirectUriFrom(Uri.base),
    if (provider == 'onedrive') ...[
      OAuthConstants.nativeRedirectUri,
      local(null),
    ] else
      for (final port in OAuthConstants.loopbackPortsForProvider(provider))
        local(port),
  ];
}

/// "Sign in with" of Google Drive, OneDrive and Dropbox: Syncter's app, or an
/// app the person registered at the provider themselves.
class OwnStorageAppSection extends StatelessWidget {
  const OwnStorageAppSection({
    super.key,
    required this.provider,
    required this.ownApp,
    required this.onChanged,
    required this.keptNote,
    required this.savedClientId,
    required this.clientId,
    required this.clientSecret,
    required this.enabled,
  });

  final String provider;
  final bool ownApp;
  final ValueChanged<bool> onChanged;

  /// Where Syncter keeps the own app and who can use it, empty until known.
  final String keptNote;

  /// The shortened client ID of the app that is already saved, if any.
  final String? savedClientId;
  final TextEditingController clientId;
  final TextEditingController clientSecret;
  final bool enabled;

  String get _note => switch ((provider, ownApp)) {
    ('google', true) => 'Syncter can open all files in your Drive.',
    ('google', false) =>
      'Syncter sees only the files it makes in your Drive. To use folders that '
          'are already there, choose “My own app”.',
    (_, true) => 'Use this when your company or your server needs its own app.',
    (_, false) => '',
  };

  Future<void> _openGuide() async {
    try {
      await launchUrl(
        Uri.parse(AppLinks.ownStorageApp),
        mode: LaunchMode.externalApplication,
      );
    } on Object catch (error) {
      debugPrint('[OwnStorageApp] guide link failed: $error');
    }
  }

  void _copy(BuildContext context, String value) {
    unawaited(Clipboard.setData(ClipboardData(text: value)));
    showToneToast(context, message: 'Copied');
  }

  @override
  Widget build(BuildContext context) {
    final redirects = ownStorageAppRedirects(provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ToneSectionLabel('Sign in with'),
        ToneSelectField<bool>(
          value: ownApp,
          options: const [
            ToneSelectOption(value: false, label: 'Syncter’s app'),
            ToneSelectOption(value: true, label: 'My own app'),
          ],
          onChanged: enabled ? (value) => onChanged(value ?? false) : null,
        ),
        if (_note.isNotEmpty) ...[const SizedBox(height: 8), ToneNote(_note)],
        if (ownApp) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ToneLink(
              label: 'How to make one',
              color: ToneRole.device.accent(Theme.of(context).brightness),
              onTap: () => unawaited(_openGuide()),
            ),
          ),
          const SizedBox(height: 12),
          if (redirects.isEmpty)
            const ToneNote('Choose the type “Desktop app” at Google.')
          else ...[
            const ToneSectionLabel('Redirect addresses to enter there'),
            ToneCard(
              child: Column(
                children: [
                  for (final address in redirects)
                    ToneListRow(
                      title: address,
                      titleStyle: context.toneBody.copyWith(fontSize: 13),
                      minHeight: 48,
                      trailingChevron: false,
                      trailing: ToneLink(
                        label: 'Copy',
                        semanticLabel: 'Copy $address',
                        onTap: () => _copy(context, address),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          ToneField(
            controller: clientId,
            label: 'Client ID',
            hint: savedClientId == null
                ? 'Paste the client ID'
                : 'Saved: $savedClientId',
            note: savedClientId == null
                ? null
                : 'Leave this empty to use the saved app.',
            enabled: enabled,
          ),
          if (ownStorageAppNeedsSecret(provider)) ...[
            const SizedBox(height: 20),
            ToneField(
              controller: clientSecret,
              label: 'Client secret',
              hint: savedClientId == null ? 'Paste the client secret' : 'Saved',
              obscureText: true,
              enabled: enabled,
            ),
          ],
          if (keptNote.isNotEmpty) ...[
            const SizedBox(height: 12),
            ToneNote(keptNote),
          ],
        ],
      ],
    );
  }
}
