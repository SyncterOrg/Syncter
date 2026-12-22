import '../../../core/widgets/tone/tone_tokens.dart';
import 'location_models.dart';

/// Whether a Location ID is a connection (`conn:`).
bool isConnectionLocationId(String id) => id.startsWith('conn:');

/// Whether a Location ID is a sync pair side (`pair:<pairID>/a|b[/rel]`).
bool isPairLocationId(String id) => id.startsWith('pair:');

/// The root of a sync pair in Files: side a at the top of the pair.
bool isPairRootId(String id) {
  if (!isPairLocationId(id)) return false;
  return id.split('/').length == 2 && id.endsWith('/a');
}

/// The sync pair ID inside a pair Location ID.
String pairIdOf(String id) => id.substring('pair:'.length).split('/').first;

/// Keep label of a connection item: whether it is kept on this device, and
/// whether its copy is there. Files that are not kept say "Online only".
/// Folders that are not kept have no label.
String? keepStatusLabel(FileEntry entry) {
  if (entry.pinned) {
    return entry.present ? 'Kept on device' : 'Kept · downloading';
  }
  return entry.isFolder ? null : 'Online only';
}

/// The sentence a sync pair row shows for its status. [error] is the reason
/// class of an `error` row: `too_large` reads "Too large for `<storage>`" when
/// [storage] names the pair's storage, else "Too large"; any other reason
/// reads "Storage refused this file".
String pairStatusLabel(String status, {String error = '', String? storage}) =>
    switch (status) {
      'synced' => 'Synced',
      'syncing' => 'Syncing',
      'conflict' => 'Conflict · Review',
      'pending' => 'Waiting to sync',
      'error' when error == 'too_large' =>
        storage == null || storage.isEmpty
            ? 'Too large'
            : 'Too large for $storage',
      'error' => 'Storage refused this file',
      _ => '',
    };

/// The details line under a refused file's status: the reason the storage
/// gave. Null when the row has none (a sync pair row that is not an error, or
/// a size refusal, which the status already says).
String? pairErrorDetail(String status, String error) {
  if (status != 'error') return null;
  return switch (error) {
    'too_large' => null,
    'quota_exceeded' => 'Storage is full',
    'name_invalid' => 'Name not allowed by this storage',
    'permission_denied' => 'No permission at this storage',
    _ => 'Storage refused this file',
  };
}

/// One STATUS cell: its text, the colour role it is drawn in, the icon beside
/// it and a details line under it. Null parts draw plain.
typedef FileStatusCell = ({
  String text,
  ToneRole? role,
  String? icon,
  String? detail,
});

/// Icon beside a sync pair status: check, sync arrows, warning, cross.
String? pairStatusIcon(String status) => switch (status) {
  'synced' => 'check',
  'syncing' => 'refresh-cw',
  'conflict' => 'triangle-alert',
  'error' => 'x',
  _ => null,
};

/// Colour of a sync pair status: green synced, violet syncing, amber conflict,
/// rose when the storage refused the file.
ToneRole? pairStatusRole(String status) => switch (status) {
  'synced' => ToneRole.green,
  'syncing' => ToneRole.violet,
  'conflict' => ToneRole.amber,
  'error' => ToneRole.rose,
  _ => null,
};

/// Colour of a connection item's keep state: green when kept and present,
/// violet while it downloads, plain when online only.
ToneRole? keepStatusRole(FileEntry entry) {
  if (!entry.pinned) return null;
  return entry.present ? ToneRole.green : ToneRole.violet;
}
