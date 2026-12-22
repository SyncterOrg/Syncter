import 'dart:async';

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
import '../application/name_search.dart';
import '../application/place_sections.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import '../domain/search_path.dart';
import 'files_batch.dart';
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
  Timer? _typing;

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  /// Searches once the person stops typing. An empty field clears at once.
  void _typed(String value) {
    _typing?.cancel();
    if (value.trim().isEmpty) return _search(value);
    _typing = Timer(const Duration(milliseconds: 250), () => _search(value));
  }

  void _search(String value) {
    _typing?.cancel();
    if (value.trim() != _query) setState(() => _query = value.trim());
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
            onChanged: _typed,
            onFieldSubmitted: _search,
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
    final places = ref.watch(indexedPlacesProvider).value ?? const [];
    final building = ref.watch(indexBuildsProvider);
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
          final known = {for (final row in list) row.place};
          // A place that is gone keeps its names until its index is off.
          final all = [
            ...list,
            for (final place in indexed)
              if (!known.contains(place))
                IndexRow(
                  title: 'Not set up any more',
                  place: place,
                  backup: place.startsWith('snap:'),
                ),
          ];
          final connections = [
            for (final row in all)
              if (!row.backup) row,
          ];
          final backups = [
            for (final row in all)
              if (row.backup) row,
          ];
          final rebuildable = [
            for (final row in list)
              if (indexed.contains(row.place)) row,
          ];
          final busy = _rebuilding || building.isNotEmpty;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (connections.isNotEmpty) ...[
                const ToneSectionLabel('Connections'),
                ToneGroupCard(
                  children: [
                    for (final row in connections)
                      _toggle(row, indexed, building),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (backups.isNotEmpty) ...[
                const ToneSectionLabel('Backups'),
                ToneGroupCard(
                  children: [
                    for (final row in backups) _toggle(row, indexed, building),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (rebuildable.isNotEmpty)
                ToneButton(
                  label: 'Rebuild index',
                  kind: ToneButtonKind.secondary,
                  expand: true,
                  loading: busy,
                  onPressed: busy ? null : () => _rebuild(rebuildable),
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

  Widget _toggle(
    IndexRow row,
    Set<String> indexed,
    Map<String, String> building,
  ) {
    final on = indexed.contains(row.place);
    final reading = building.containsKey(row.place);
    return ToneToggleRow(
      title: row.title,
      subtitle: reading
          ? 'Reading names… Tap to stop.'
          : on
          ? 'Indexed'
          : 'Not indexed',
      value: on || reading,
      onChanged: (_) => _setOn(row, on: !on, reading: reading),
    );
  }

  Future<void> _setOn(
    IndexRow row, {
    required bool on,
    required bool reading,
  }) async {
    final builds = ref.read(indexBuildsProvider.notifier);
    try {
      if (reading) {
        await builds.stop(row.place);
      } else if (on) {
        await builds.turnOn(row.place);
      } else {
        await builds.turnOff(row.place);
      }
    } catch (error) {
      if (_isStopped(error)) return;
      debugPrint('[FilesIndex] toggle failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  Future<void> _rebuild(List<IndexRow> rows) async {
    setState(() {
      _rebuilding = true;
      _message = null;
    });
    final builds = ref.read(indexBuildsProvider.notifier);
    var names = 0;
    var read = 0;
    await runForEach(
      context,
      rows,
      nameOf: (row) => row.title,
      done: 'indexed',
      work: (row) async {
        try {
          names += await builds.rebuild(row.place);
          read++;
        } catch (error) {
          if (!_isStopped(error)) rethrow;
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _rebuilding = false;
      if (read > 0) _message = 'Indexed $names names.';
    });
  }

  bool _isStopped(Object error) =>
      error is LocationsException && error.code == 'CANCELLED';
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
