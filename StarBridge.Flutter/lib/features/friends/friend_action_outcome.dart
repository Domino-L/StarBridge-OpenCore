import '../common/sanction.dart';
import 'friends_module.dart';

/// A stable display key for one person across directory reads. Command and
/// chat references rotate; the game ID and callsign do not.
String friendIdentityKey(FriendRow row) =>
    '${row.gameId.trim().toLowerCase()}|${row.callsign.trim().toLowerCase()}';

/// The result of one friend command, shown on the row it came from instead of
/// moving the user to another list. [error] is null on success. When the row
/// leaves the current list (accepted, withdrawn, unblocked…) [kept] holds a
/// display-only copy at [index] until the next explicit refresh, section or
/// search change.
final class FriendActionOutcome {
  const FriendActionOutcome(
    this.identity,
    this.action, {
    this.name,
    this.error,
    this.sanction,
    this.kept,
    this.index = 0,
  });
  final String identity;
  final String action;
  final String? name;
  final String? error;
  final Sanction? sanction;
  final FriendRow? kept;
  final int index;
  bool get success => error == null;

  bool matches(FriendRow row) => friendIdentityKey(row) == identity;

  /// The visible list with [kept] restored at its old position when the
  /// person is no longer in it.
  List<FriendRow> apply(List<FriendRow> rows) {
    final row = kept;
    if (row == null || rows.any(matches)) return rows;
    return [...rows]..insert(index.clamp(0, rows.length), row);
  }
}

/// The definite no-write refusals a row can explain on its own.
const friendDefiniteRefusals = {
  'busy',
  'rateLimited',
  'cooldown',
  'tooManyPending',
  'rejected',
};
