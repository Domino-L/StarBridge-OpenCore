import 'official_fleet_members_models.dart';

/// 0.7.4 TODO 83 R1/R2: a member still listed but no longer offering the
/// same profile target, identity or identity-visible details (for example
/// now restricted, or re-linked to another person) withdraws the access a
/// profile page may have been opened with.
bool withdrawsOfficialFleetProfileAccess(
  List<OfficialFleetMember> before,
  List<OfficialFleetMember> after,
) {
  final next = {for (final member in after) member.memberRef: member};
  for (final old in before) {
    if (old.profileTargetRef == null && old.avatarImageData == null) continue;
    final now = next[old.memberRef];
    if (now == null) continue;
    // R2: the Host may re-link the same member reference to another person
    // without changing the reference or target. The row carries no subject
    // id, so any identity-visible change also revokes (a needless revoke
    // only shows the refresh notice).
    if (now.profileTargetRef != old.profileTargetRef ||
        now.identityState != old.identityState ||
        now.avatarImageData != old.avatarImageData ||
        now.callsign != old.callsign ||
        now.gameId != old.gameId ||
        now.avatarUrl != old.avatarUrl) {
      return true;
    }
  }
  return false;
}
