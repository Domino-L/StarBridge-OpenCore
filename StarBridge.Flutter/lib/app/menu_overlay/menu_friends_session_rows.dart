import '../../features/common/last_online_days.dart';
import '../../features/friends/friend_action_outcome.dart';
import '../../features/friends/friends_module.dart';

/// What a command left on its row for the menu renderer: the action, and an
/// error code when it was refused. [kept] is a display copy shown where the
/// person used to be after they left the current list.
typedef MenuFriendOutcome = ({
  String identity,
  String action,
  String? error,
  FriendRow? kept,
  int index,
  bool requests,
});

/// Error codes a row may explain on its own (definite refusals and a row
/// that changed before the command left).
const menuFriendRowErrors = {...friendDefiniteRefusals, 'targetChanged'};

const menuFriendCommandNames = {
  'send',
  'accept',
  'reject',
  'cancel',
  'remove',
  'block',
  'unblock',
};

/// Commands that always ask first in the renderer (D118 甲).
const menuFriendDangerCommands = {'remove', 'block'};

String menuFriendRelationAfter(String action) => switch (action) {
  'send' => 'outgoing',
  'accept' => 'friend',
  'block' => 'blocked',
  _ => 'none',
};

/// One row on the wire. Only bounded text, an opaque key and a bounded inline
/// avatar cross engines; no target refs, grants, URLs or unfiltered maps.
Map<String, Object?> menuFriendRowWire(
  FriendRow row, {
  required String? key,
  required String? avatar,
  MenuFriendOutcome? outcome,
  bool kept = false,
}) {
  final friend = row.relationship == 'friend';
  return {
    'name': menuFriendText(row.callsign.isEmpty ? row.gameId : row.callsign),
    if (row.identityUnavailable) 'identityUnavailable': true,
    if (row.gameId.isNotEmpty) 'gameId': menuFriendText(row.gameId),
    if (row.notAddableHere) 'notAddable': true,
    'key': key,
    'avatar': avatar,
    'relation':
        const {
          'friend',
          'incoming',
          'outgoing',
          'blocked',
          'none',
        }.contains(row.relationship)
        ? row.relationship
        : 'none',
    if (outcome != null)
      'result': {
        'action': outcome.action,
        if (outcome.error != null) 'error': outcome.error,
      },
    if (kept) 'kept': true,
    if (friend && !kept && row.shared['presence'] == 'InGame') ...{
      'details': {
        for (final field in const [
          'serverId',
          'serverRegion',
          'ship',
          'location',
        ])
          if (row.shared[field] is String)
            field: menuFriendDetailText(row.shared[field] as String),
        if (row.shared['sameServer'] is bool)
          'sameServer': row.shared['sameServer'],
      },
      'detailLabels': {
        for (final field in const ['ship', 'location'])
          if (row.shared[field] is String && row.sharedLabels[field] != null)
            field: {
              for (final locale in const ['en', 'zhHans', 'zhHant'])
                if (row.sharedLabels[field]![locale] != null)
                  locale: menuFriendDetailText(
                    row.sharedLabels[field]![locale]!,
                  ),
            },
      },
    },
    'presence': switch (friend && !kept ? row.shared['presence'] : null) {
      'InGame' => 'inGame',
      'AppOnline' => 'online',
      'Away' => 'away',
      'Offline' => 'offline',
      _ => 'unknown',
    },
    // User 11-27: an offline friend shows how long ago, like the member table.
    // Only for a shared "Offline"; hidden or unknown presence carries nothing.
    if (friend && !kept && row.shared['presence'] == 'Offline')
      'lastOnlineDays': _lastOnlineDays(row.shared),
  };
}

int? _lastOnlineDays(Map<String, Object?> shared) {
  try {
    return resolveLastOnlineDays(shared);
  } on FormatException {
    return null;
  }
}

/// The outcome for [row] when it is the person the last command acted on.
MenuFriendOutcome? menuFriendOutcomeFor(
  MenuFriendOutcome? outcome,
  FriendRow row,
) => outcome != null && friendIdentityKey(row) == outcome.identity
    ? outcome
    : null;

String? menuFriendAvatar(String? value) =>
    value != null &&
        value.length <= 128 * 1024 &&
        (value.startsWith('data:image/png;base64,') ||
            value.startsWith('data:image/jpeg;base64,'))
    ? value
    : null;

String menuFriendText(String value) {
  final clean = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
  return clean.length <= 128 ? clean : clean.substring(0, 128);
}

String menuFriendDetailText(String value) {
  final clean = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
  return clean.length <= 512 ? clean : clean.substring(0, 512);
}

/// Where [key] sits in [view] (main list or requests sublist), so a kept row
/// returns to the same place.
(int, bool) menuFriendRowIndex(Map<String, Object?> view, String key) {
  for (final group in const ['rows', 'requests']) {
    final rows = view[group];
    if (rows is! List) continue;
    final index = rows.indexWhere((row) => row is Map && row['key'] == key);
    if (index >= 0) return (index, group == 'requests');
  }
  return (0, false);
}

/// A display copy for a person who left the current list. After accepting,
/// it carries the new friend's chat reference so "发消息" works in place.
FriendRow menuFriendKeptRow(
  FriendsSnapshot directory,
  FriendRow row,
  String action,
) {
  final identity = friendIdentityKey(row);
  final moved = [for (final group in directory.groups.values) ...group]
      .where((r) => friendIdentityKey(r) == identity)
      .firstOrNull;
  final friend = moved?.relationship == 'friend' ? moved : null;
  return FriendRow(
    row.callsign,
    row.gameId,
    moved?.relationship ?? menuFriendRelationAfter(action),
    row.updatedAt,
    avatar: row.avatar,
    chatTargetRef: friend?.chatTargetRef,
    conversationKey: friend?.conversationKey,
    shared: friend?.shared ?? const {},
    sharedLabels: friend?.sharedLabels ?? const {},
  );
}
