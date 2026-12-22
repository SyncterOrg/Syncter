import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_card.dart';
import '../../files/presentation/files_rows_sliver.dart';

/// The versions of a backup, as rows in a sheet. A backup that runs every
/// hour has thousands: a long list scrolls on its own and builds only the
/// rows on screen.
class VersionRows extends StatelessWidget {
  const VersionRows({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
  });

  static const _maxBuiltAtOnce = 40;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    if (itemCount <= _maxBuiltAtOnce) {
      return ToneGroupCard(
        children: [
          for (var index = 0; index < itemCount; index++)
            itemBuilder(context, index),
        ],
      );
    }
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.55,
      child: CustomScrollView(
        primary: false,
        slivers: [
          FilesRowsSliver(itemCount: itemCount, itemBuilder: itemBuilder),
        ],
      ),
    );
  }
}
