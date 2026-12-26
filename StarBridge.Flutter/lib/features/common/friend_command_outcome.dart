import 'sanction_notice.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../friends/friends_module.dart';

/// Error codes that have their own `friends.<code>` sentence in all three
/// languages. Any other code reads as `friends.rejected`.
const friendCommandErrorKeys = {
  'busy',
  'cooldown',
  'forbidden',
  'identityUnavailable',
  'outcomeUnknown',
  'rateLimited',
  'refreshRequired',
  'rejected',
  'targetChanged',
  'tooManyPending',
  'unavailable',
};

/// The sentence for a friend command result: success per action, a known
/// error code as `friends.<code>`, an unconfirmed outcome without a code as
/// `friends.outcomeUnknown`, anything else as `friends.rejected` — never a raw
/// key (there are no `friends.error.*` keys).
String friendCommandMessageKey(FriendCommandResult result, String action) {
  if (result.status == 'accepted') return 'friends.success.$action';
  final code = result.error;
  if (code != null && friendCommandErrorKeys.contains(code)) {
    return 'friends.$code';
  }
  if (code == null && result.status == 'unknown') {
    return 'friends.outcomeUnknown';
  }
  return 'friends.rejected';
}

/// The timed bar after a friend command run from a menu (avatar menu, chat
/// list right-click): the sentence from [friendCommandMessageKey], green on
/// success, red only for an explicit rejection, blue otherwise.
void showFriendCommandOutcome(
  BuildContext context,
  FriendCommandResult result,
  String action,
) {
  final strings = AppStrings.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    starBridgeTimedSnackBar(
      tone: switch (result.status) {
        'accepted' when action != 'cancel' => ActionTone.success,
        // Only an explicit rejection is an error; cancelled, unknown or
        // unrecognised outcomes stay info blue (user: 判不准按提示).
        'rejected' => ActionTone.danger,
        _ => ActionTone.info,
      },
      content: result.sanction == null
          ? Text(strings.text(friendCommandMessageKey(result, action)))
          : SanctionNotice(result.sanction!),
    ),
  );
}
