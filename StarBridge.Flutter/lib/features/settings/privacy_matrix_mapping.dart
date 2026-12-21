import 'dart:convert';

import 'local_privacy_settings.dart';
import 'sync_privacy_models.dart';

/// Matrix row identifiers are also the settings search/accessibility contract.
const privacyMatrixRows = ['presence', 'server', 'ship', 'location'];
const privacyLocalBits = {'presence': 1, 'server': 8, 'ship': 2, 'location': 4};
const privacyFriendBits = {
  'presence': 33,
  'server': 6,
  'ship': 8,
  'location': 16,
};

bool privacyFriendValue(FriendVisibilityDefaults defaults, String row) =>
    switch (row) {
      'presence' => defaults.presence,
      'server' => defaults.serverDetails,
      'ship' => defaults.ship,
      'location' => defaults.location,
      _ => throw ArgumentError.value(row),
    };

FriendVisibilityDefaults privacyEditFriend(
  FriendVisibilityDefaults defaults,
  String row,
  bool value,
) => switch (row) {
  'presence' => defaults.copyWith(presence: value, lastOnline: value),
  'server' => defaults.copyWith(serverRelation: value, serverDetails: value),
  'ship' => defaults.copyWith(ship: value),
  'location' => defaults.copyWith(location: value),
  _ => throw ArgumentError.value(row),
};

int privacySetBit(int fields, int bit, bool value) =>
    value ? fields | bit : fields & ~bit;

LocalPrivacySettings privacyEditRoom(
  LocalPrivacySettings settings,
  String row,
  bool value,
) => settings.copyWith(
  roomFields: privacySetBit(settings.roomFields, privacyLocalBits[row]!, value),
);

/// Rebase an advanced editor's explicit changes onto the last acknowledgement.
/// Whole-document ports must not publish another queued row's stale draft.
LocalPrivacySettings privacyRebaseLocal(
  LocalPrivacySettings current,
  LocalPrivacySettings before,
  LocalPrivacySettings edited,
) {
  Object? merge(Object? actual, Object? old, Object? next, String key) {
    if (jsonEncode(old) == jsonEncode(next)) return actual;
    if (old is Map && next is Map && actual is Map) {
      return <String, Object?>{
        for (final k in {...actual.keys, ...next.keys}.cast<String>())
          k: merge(actual[k], old[k], next[k], k),
      };
    }
    if (key == 'fields' && actual is int && old is int && next is int) {
      final changed = old ^ next;
      return (actual & ~changed) | (next & changed);
    }
    if (key == 'communities' &&
        actual is List &&
        (old is List || old == null) &&
        next is List) {
      String identity(dynamic scope) =>
          '${scope['code'].toString().toLowerCase()}:${scope['joinedAt']}';
      final oldRows = {
        for (final row in (old as List? ?? const [])) identity(row): row,
      };
      final nextRows = {for (final row in next) identity(row): row};
      final actualRows = {for (final row in actual) identity(row): row};
      return [
        for (final id in {...actualRows.keys, ...nextRows.keys})
          if (!(oldRows.containsKey(id) && !nextRows.containsKey(id)))
            if (!oldRows.containsKey(id) && nextRows.containsKey(id))
              nextRows[id]
            else if (!nextRows.containsKey(id))
              actualRows[id]
            else
              merge(
                actualRows[id] ?? oldRows[id],
                oldRows[id],
                nextRows[id],
                '',
              ),
      ];
    }
    return next;
  }

  return LocalPrivacySettings.fromJson(
    (merge(current.toJson(), before.toJson(), edited.toJson(), '') as Map)
        .cast<String, Object?>(),
  );
}
