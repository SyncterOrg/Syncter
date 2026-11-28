import 'package:flutter/material.dart';

import '../../../core/widgets/quiet_ui.dart';

/// A quiet checkbox with a label and, when needed, one helper line.
///
/// The whole row toggles; the checkbox keeps a stable key so tests can target
/// the control directly.
class VaultCheckboxRow extends StatelessWidget {
  const VaultCheckboxRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.checkboxKey,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final String title;
  final String? subtitle;
  final Key? checkboxKey;

  @override
  Widget build(BuildContext context) {
    // One node: the checkbox reads with its title instead of as "0".
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 32,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Checkbox(
                    key: checkboxKey,
                    value: value,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (next) => onChanged(next ?? false),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: context.quietBodySm.copyWith(
                        color: context.quietInk,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(subtitle!, style: context.quietHint),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
