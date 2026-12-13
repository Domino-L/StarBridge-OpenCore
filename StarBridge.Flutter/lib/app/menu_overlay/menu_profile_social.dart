import 'menu_friends_session_rows.dart'
    show menuFriendCommandNames, menuFriendDangerCommands;

/// D117 part 2: what a visitor profile window in the game menu may know about
/// the relationship. Command names only: the primary engine keeps every
/// reference and revalidates each command (see MenuProfilesSession.command).
final class MenuProfileSocial {
  const MenuProfileSocial({
    required this.relationship,
    required this.actions,
    this.chat = false,
    this.busy = false,
    this.failed = false,
    this.missing = false,
    this.reading = false,
    this.chatMissed = 0,
    this.result,
  });

  static const _relationships = {
    'none',
    'friend',
    'incoming',
    'outgoing',
    'blocked',
    // D117 R1 P2: no usable row (not read yet, or the read failed).
    'unknown',
  };

  final String relationship;
  final List<String> actions;
  final bool chat, busy;

  /// The relationship read failed: the window offers a retry.
  final bool failed;

  /// The read succeeded but found no relationship: also offers a retry.
  final bool missing;

  /// The relationship is being read.
  final bool reading;

  /// Counts "message" clicks that met a renewing relationship (D117 R2 P2).
  final int chatMissed;
  final MenuProfileFriendResult? result;

  /// Reads the `social`, `friendBusy` and `friendResult` keys of a ready
  /// profile view. Anything unexpected is dropped rather than trusted.
  static MenuProfileSocial? parse(Map<Object?, Object?> view) {
    final social = view['social'];
    if (social is! Map) return null;
    final relationship = social['relationship'];
    final actions = social['actions'];
    if (relationship is! String ||
        !_relationships.contains(relationship) ||
        actions is! List) {
      return null;
    }
    return MenuProfileSocial(
      relationship: relationship,
      actions: [
        if (relationship != 'unknown')
          for (final action in actions.take(8))
            if (action is String && menuFriendCommandNames.contains(action))
              action,
      ],
      chat: relationship != 'unknown' && social['chat'] == true,
      busy: view['friendBusy'] == true,
      failed: relationship == 'unknown' && social['failed'] == true,
      missing:
          relationship == 'unknown' &&
          social['failed'] != true &&
          social['missing'] == true,
      reading: relationship == 'unknown' && social['reading'] == true,
      chatMissed: switch (view['chatMissed']) {
        final int count when count > 0 => count,
        _ => 0,
      },
      result: MenuProfileFriendResult.parse(view['friendResult']),
    );
  }
}

/// Friend command errors the window can explain (FriendsCommandDirectory and
/// BridgeFriendsAdapter); anything else is dropped and reads as a rejection.
const menuProfileFriendErrors = {
  'busy',
  'targetChanged',
  'identityUnavailable',
  'forbidden',
  'refreshRequired',
  'cooldown',
  'tooManyPending',
  'rateLimited',
  'rejected',
  'outcomeUnknown',
  'hostUnavailable',
};

final class MenuProfileFriendResult {
  const MenuProfileFriendResult(
    this.seq,
    this.command,
    this.status, [
    this.error,
  ]);
  final int seq;
  final String command, status;
  final String? error;

  static MenuProfileFriendResult? parse(Object? value) {
    if (value is! Map) return null;
    final seq = value['seq'], command = value['command'];
    final status = value['status'], error = value['error'];
    if (seq is! int ||
        seq < 1 ||
        command is! String ||
        !menuFriendCommandNames.contains(command) ||
        status is! String ||
        !const {
          'accepted',
          'rejected',
          'unknown',
          'cancelled',
        }.contains(status)) {
      return null;
    }
    return MenuProfileFriendResult(
      seq,
      command,
      status,
      menuProfileFriendErrors.contains(error) ? error as String : null,
    );
  }
}

/// Whether a command must come from the confirmation dialog ('confirm').
bool menuProfileCommandNeedsConfirm(String command) =>
    menuFriendDangerCommands.contains(command);

/// The `profileAction` arguments sent to the primary engine. A friend command
/// carries its mode ('run' / 'confirm') and command name, nothing else.
Map<String, Object?> menuProfileActionArguments(
  Object? opening,
  String action,
  String window,
  String source,
  String key,
) => {
  'opening': opening,
  'action': action,
  'window': window,
  if (action == 'friend') ...{
    'mode': source,
    'command': key,
  } else ...{
    'source': source,
    'key': key,
  },
};
