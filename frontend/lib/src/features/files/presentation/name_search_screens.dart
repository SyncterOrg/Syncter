import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/presentation/gate_ui.dart';
import '../application/backup_places.dart';
import '../application/files_providers.dart';
import '../application/name_search.dart';
import '../application/place_sections.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import '../domain/search_path.dart';
import 'files_errors.dart';
import 'files_widgets.dart';

/// The "Search all indexed places" row under the folder filter. It shows
/// while the filter has text.
class SearchAllRow extends StatelessWidget {
  const SearchAllRow({
    super.key,
    required this.query,
    required this.onOpenFolder,
  });

  final String query;
  final ValueChanged<FolderPath> onOpenFolder;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ToneGroupCard(
        children: [
          ToneListRow(
            title: 'Search all indexed places',
            leading: const ToneRowGlyph('search'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NameSearchScreen(
                  initialQuery: query,
                  onOpenFolder: onOpenFolder,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The title of a place for a search result or an index row: the name the
/// sidebar shows, or the backup's name.
String placeTitleFor(WidgetRef ref, String place) {
  final sections =
      ref.read(placeSectionsProvider).asData?.value ?? const <PlaceSection>[];
  for (final section in sections) {
    for (final item in section.items) {
      final target = item.target;
      if (target is FolderTarget && target.path.place.id == '$place/') {
        return item.title;
      }
    }
  }
  if (place.startsWith('snap:')) {
    final repository = ref
        .read(backupsByTokenProvider)
        .asData
        ?.value[place.substring('snap:'.length)];
    if (repository != null) return repository.name;
  }
  return place;
}

/// Names that match a query across the indexed places. A hit opens in Files.
class NameSearchScreen extends ConsumerStatefulWidget {
  const NameSearchScreen({
    super.key,
    required this.initialQuery,
    required this.onOpenFolder,
  });

  final String initialQuery;
  final ValueChanged<FolderPath> onOpenFolder;

  @override
  ConsumerState<NameSearchScreen> createState() => _NameSearchScreenState();
}

class _NameSearchScreenState extends ConsumerState<NameSearchScreen> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initialQuery,
  );
  late String _query = widget.initialQuery.trim();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Watched so the place titles fill in once the places load.
    ref
      ..watch(placeSectionsProvider)
      ..watch(backupsByTokenProvider);
    return ToneGateScaffold(
      title: 'Search',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneField(
            controller: _text,
            hint: 'Search indexed places',
            autofocus: widget.initialQuery.isEmpty,
            onChanged: (value) => setState(() => _query = value.trim()),
          ),
          const SizedBox(height: 16),
          if (_query.isEmpty) const SizedBox.shrink() else _results(context),
        ],
      ),
    );
  }

  Widget _results(BuildContext context) {
    final hits = ref.watch(nameSearchProvider(_query));
    return hits.when(
      loading: () => const Padding(
        padding: EdgeInsets.only(top: 32),
        child: Center(child: ToneLoader()),
      ),
      error: (error, _) {
        if (error is LocationsException && error.code == 'INDEX_OFF') {
          return FilesMessage(
            subject: ToneIllustrationSubject.files,
            title: 'The search index is off',
            body: 'Turn it on for a connection or backup to search its names.',
            actionLabel: 'Search index',
            onAction: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const SearchIndexScreen(),
              ),
            ),
          );
        }
        debugPrint('[FilesSearch] failed: ${error.runtimeType}');
        return FilesMessage(
          subject: ToneIllustrationSubject.error,
          title: "Couldn't search",
          body: uiErrorMessage(error),
        );
      },
      data: (items) {
        if (items.isEmpty) {
          return FilesMessage(
            subject: ToneIllustrationSubject.files,
            title: 'Nothing matches “$_query”',
            body: 'Only indexed places are searched. Local folders are left to the OS search.',
          );
        }
        return ToneGroupCard(
          children: [
            for (final hit in items)
              ToneListRow(
                title: hit.name,
                subtitle: _folders(hit),
                leading: ToneRowGlyph(hit.isFolder ? 'folder' : 'file-text'),
                trailing: _PlaceChip(placeTitleFor(ref, hit.place)),
                trailingChevron: false,
                onTap: () => _open(hit),
              ),
          ],
        );
      },
    );
  }

  /// The folders above the hit, joined as "projects › 2026". The hit's path
  /// ends with its own name, which the row title already shows.
  String? _folders(SearchHit hit) {
    final folders = [
      for (final name in hit.path.split('/'))
        if (name.isNotEmpty) name,
    ];
    if (folders.isNotEmpty) folders.removeLast();
    return folders.isEmpty ? null : folders.join(' › ');
  }

  void _open(SearchHit hit) {
    final path = searchHitPath(hit, placeTitle: placeTitleFor(ref, hit.place));
    final navigator = Navigator.of(context);
    final onOpenFolder = widget.onOpenFolder;
    navigator.pop();
    onOpenFolder(path);
  }
}

/// Settings > Search index: one toggle per connection and backup. Local
/// folders are not listed.
class SearchIndexScreen extends ConsumerStatefulWidget {
  const SearchIndexScreen({super.key});

  @override
  ConsumerState<SearchIndexScreen> createState() => _SearchIndexScreenState();
}

class _SearchIndexScreenState extends ConsumerState<SearchIndexScreen> {
  String? _message;
  bool _rebuilding = false;

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(indexSettingsRowsProvider);
    final places = ref.watch(indexedPlacesProvider).asData?.value ?? const [];
    final indexed = {
      for (final place in places)
        if (place.indexed) place.place,
    };
    return ToneGateScaffold(
      title: 'Search index',
      subtitle: 'Names only, stored on this device. Local folders are left to the OS search.',
      onBack: () => Navigator.of(context).maybePop(),
      maxPhoneWidth: 560,
      child: rows.when(
        loading: () => const Center(child: ToneLoader()),
        error: (error, _) => FilesMessage(
          subject: ToneIllustrationSubject.error,
          title: "Couldn't load your places",
          body: uiErrorMessage(error),
        ),
        data: (list) {
          final connections = [
            for (final row in list)
              if (!row.backup) row,
          ];
          final backups = [
            for (final row in list)
              if (row.backup) row,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (connections.isNotEmpty) ...[
                const ToneSectionLabel('Connections'),
                ToneGroupCard(
                  children: [
                    for (final row in connections) _toggle(row, indexed),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (backups.isNotEmpty) ...[
                const ToneSectionLabel('Backups'),
                ToneGroupCard(
                  children: [for (final row in backups) _toggle(row, indexed)],
                ),
                const SizedBox(height: 16),
              ],
              if (indexed.isNotEmpty)
                ToneButton(
                  label: 'Rebuild index',
                  kind: ToneButtonKind.secondary,
                  expand: true,
                  loading: _rebuilding,
                  onPressed: _rebuilding ? null : () => _rebuild(indexed),
                ),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(_message!, style: context.toneCaption),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _toggle(IndexRow row, Set<String> indexed) {
    final on = indexed.contains(row.place);
    return ToneToggleRow(
      title: row.title,
      subtitle: on ? 'Indexed' : 'Not indexed',
      value: on,
      onChanged: (value) => _setOn(row, value),
    );
  }

  Future<void> _setOn(IndexRow row, bool on) async {
    try {
      await ref.read(nameIndexServiceProvider).setOn(row.place, on: on);
    } catch (error) {
      debugPrint('[FilesIndex] toggle failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
    ref.invalidate(indexedPlacesProvider);
  }

  Future<void> _rebuild(Set<String> indexed) async {
    setState(() {
      _rebuilding = true;
      _message = null;
    });
    var names = 0;
    try {
      final service = ref.read(nameIndexServiceProvider);
      for (final place in indexed) {
        names += await service.rebuild(
          place,
          requestId: 'rebuild-$place-${DateTime.now().microsecondsSinceEpoch}',
        );
      }
      if (mounted) setState(() => _message = 'Indexed $names names.');
    } catch (error) {
      debugPrint('[FilesIndex] rebuild failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    } finally {
      if (mounted) setState(() => _rebuilding = false);
    }
  }
}

/// The place a search hit belongs to, as a small outlined chip.
class _PlaceChip extends StatelessWidget {
  const _PlaceChip(this.place);

  final String place;

  @override
  Widget build(BuildContext context) {
    final ink = context.mono.inkMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: ink.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(place, style: context.toneCaption.copyWith(color: ink)),
    );
  }
}
