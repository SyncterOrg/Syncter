import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/files_providers.dart';
import '../application/kept_pins.dart';
import '../domain/location_models.dart';
import '../domain/typed_path.dart';
import 'files_errors.dart';
import 'files_format.dart';
import 'files_widgets.dart';

// Sizes in the app are decimal (formatFileSize), so a typed GB is 10^9 bytes.
const _bytesPerGb = 1000 * 1000 * 1000;

/// Settings > Offline space: what kept files use, the optional limit, and the
/// kept items that wait because they are bigger than the limit.
class OfflineSpaceScreen extends ConsumerWidget {
  const OfflineSpaceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(keptPinsProvider);
    final used = kept.asData?.value.usedBytes ?? 0;
    return ToneGateScaffold(
      title: 'Offline space',
      subtitle: kept.hasValue
          ? 'Kept files use ${formatFileSize(used)} of this device.'
          : null,
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: kept.when(
        loading: () => const Center(child: ToneLoader()),
        error: (error, _) => FilesMessage(
          subject: ToneIllustrationSubject.error,
          title: "Couldn't load offline space",
          body: uiErrorMessage(error),
        ),
        data: (data) => _body(context, ref, data),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, KeptPins data) {
    final waiting = [
      for (final pin in data.pins)
        if (pin.state == 'pending') pin,
    ];
    final failed = [
      for (final pin in data.pins)
        if (pin.failed) pin,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.lowSpace) ...[
          ToneBanner(
            role: ToneRole.amber,
            title: 'Less than 5 GB free on this device.',
            body: '${formatFileSize(data.freeBytes)} free on this device.',
            actionLabel: 'Set limit',
            onAction: () => _editLimit(context, ref, data.limitBytes),
          ),
          const SizedBox(height: 16),
        ],
        ToneGroupCard(
          children: [
            ToneListRow(
              title: 'Limit',
              value: data.limitBytes == 0
                  ? 'No limit'
                  : formatFileSize(data.limitBytes),
              onTap: () => _editLimit(context, ref, data.limitBytes),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            data.limitBytes == 0
                ? 'No limit. When the limit is full, new keeps wait.'
                : 'When the limit is full, new keeps wait.',
            style: context.toneCaption,
          ),
        ),
        if (failed.isNotEmpty) ...[
          const SizedBox(height: 16),
          const ToneSectionLabel('Not downloaded'),
          ToneGroupCard(
            children: [
              for (final pin in failed)
                ToneListRow(
                  title: locationName(pin.location),
                  subtitle: "Couldn't download. Tap to try again.",
                  trailingChevron: false,
                  onTap: () => _tryAgain(context, ref, pin),
                ),
            ],
          ),
        ],
        if (waiting.isNotEmpty) ...[
          const SizedBox(height: 16),
          const ToneSectionLabel('Waiting'),
          ToneGroupCard(
            children: [
              for (final pin in waiting)
                ToneListRow(
                  title: locationName(pin.location),
                  subtitle: data.isBiggerThanLimit(pin)
                      ? 'Bigger than the space for pinned files'
                      : 'Waiting to download',
                  trailingChevron: false,
                  onTap: () => _editLimit(context, ref, data.limitBytes),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Keeping an item again starts its download again.
  Future<void> _tryAgain(
    BuildContext context,
    WidgetRef ref,
    KeptPin pin,
  ) async {
    try {
      await ref.read(pinsServiceProvider).pin(pin.location);
    } catch (error) {
      debugPrint('[OfflineSpace] try again failed: ${error.runtimeType}');
      showFilesError(context.mounted ? context : null, error);
    }
    if (context.mounted) ref.invalidate(keptPinsProvider);
  }

  Future<void> _editLimit(
    BuildContext context,
    WidgetRef ref,
    int limitBytes,
  ) async {
    await showToneSheet<void>(
      context,
      title: 'Offline space limit',
      builder: (_) => _LimitForm(limitBytes: limitBytes),
    );
  }
}

/// The limit in GB. An empty field, or 0, removes the limit.
class _LimitForm extends ConsumerStatefulWidget {
  const _LimitForm({required this.limitBytes});

  final int limitBytes;

  @override
  ConsumerState<_LimitForm> createState() => _LimitFormState();
}

class _LimitFormState extends ConsumerState<_LimitForm> {
  late final TextEditingController _gb = TextEditingController(
    text: widget.limitBytes == 0 ? '' : _gbText(widget.limitBytes),
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _gb.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          controller: _gb,
          label: 'Limit',
          hint: 'No limit',
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          trailing: const Text('GB'),
          errorText: _error,
          onFieldSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        Text(
          'When the limit is full, new keeps wait.',
          style: context.toneCaption,
        ),
        const SizedBox(height: 16),
        ToneButton(
          label: 'Save limit',
          expand: true,
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }

  Future<void> _save() async {
    final text = _gb.text.trim().replaceAll(',', '.');
    final gb = text.isEmpty ? 0.0 : double.tryParse(text);
    if (gb == null || gb < 0) {
      setState(
        () => _error = 'Enter a size in GB, or leave it empty for no limit.',
      );
      return;
    }
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await ref.read(pinsServiceProvider).setLimit((gb * _bytesPerGb).round());
      ref.invalidate(keptPinsProvider);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showFilesError(context, error);
      }
    }
  }
}

String _gbText(int bytes) {
  final gb = bytes / _bytesPerGb;
  return gb == gb.roundToDouble() ? gb.round().toString() : gb.toString();
}
