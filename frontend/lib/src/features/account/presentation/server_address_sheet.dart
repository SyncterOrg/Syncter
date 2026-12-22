import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/app_runtime.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../auth/data/sync_client_service.dart';
import '../../settings/presentation/tone_form_widgets.dart';
import 'gate_ui.dart';

abstract final class ServerAddressKeys {
  static const link = ValueKey('account.server.link');
  static const address = ValueKey('account.server.address');
  static const save = ValueKey('account.server.save');
}

/// "Use your own server" under the sign-in buttons, or the address in use once
/// one was entered. A browser page that the server itself serves has no choice
/// to offer.
class ServerAddressLink extends ConsumerWidget {
  const ServerAddressLink({super.key, this.enabled = true});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kIsWeb && AppRuntime.isEmbeddedWeb) return const SizedBox.shrink();
    final address = ref.watch(syncServerUrlProvider).asData?.value;
    final own =
        address != null && address != SyncClientService.defaultServerAddress;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: ToneGateLink(
        key: ServerAddressKeys.link,
        label: own ? 'Server: $address' : 'Use your own server',
        bottomGap: 0,
        onTap: enabled ? () => showServerAddressSheet(context) : null,
      ),
    );
  }
}

/// Sets the address the next sign-in or sign-up uses. A signed-in account keeps
/// the server it is on, so nothing opens this then.
Future<void> showServerAddressSheet(BuildContext context) {
  return showToneSheet<void>(
    context,
    title: 'Use your own server',
    subtitle: "Leave it empty to use Syncter's server.",
    builder: (_) => const _ServerAddressForm(),
  );
}

class _ServerAddressForm extends ConsumerStatefulWidget {
  const _ServerAddressForm();

  @override
  ConsumerState<_ServerAddressForm> createState() => _ServerAddressFormState();
}

class _ServerAddressFormState extends ConsumerState<_ServerAddressForm> {
  late final TextEditingController _address = TextEditingController(
    text: switch (ref.read(syncServerUrlProvider).asData?.value) {
      final String url when url != SyncClientService.defaultServerAddress =>
        url,
      _ => '',
    },
  );
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _address.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final typed = _address.text.trim();
    final url = typed.isEmpty
        ? SyncClientService.defaultServerAddress
        : parseServerAddress(typed);
    if (url == null) {
      setState(
        () => _error = 'Enter an address like https://syncter.example.com.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(syncClientServiceProvider).setServerUrl(url);
      ref.invalidate(syncServerUrlProvider);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      debugPrint('[ServerAddress] save failed: ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't save the address. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plainHttp =
        parseServerAddress(_address.text)?.startsWith('http://') ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          fieldKey: ServerAddressKeys.address,
          controller: _address,
          label: 'Server address',
          hint: 'https://syncter.example.com',
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          autofocus: true,
          enabled: !_saving,
          errorText: _error,
          onFieldSubmitted: (_) => _save(),
        ),
        if (plainHttp) ...[
          const SizedBox(height: 12),
          Text(
            'This address uses http://, which is not encrypted. Use https:// '
            'outside your own network.',
            style: context.toneBody,
          ),
        ],
        const SizedBox(height: 16),
        ToneButton(
          key: ServerAddressKeys.save,
          label: 'Save',
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
        const SizedBox(height: 8),
        ToneSheetGhostButton(
          label: 'Cancel',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
