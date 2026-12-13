import 'official_fleet_members_models.dart';

/// Current local presentation, never a publication or an audience grant.
final class OfficialFleetSelfPresence {
  const OfficialFleetSelfPresence({required this.key, this.sharingAllowed});
  final String key;
  // The receipt records sharing permission, independent of published presence.
  final bool? sharingAllowed;

  OfficialFleetMember project(OfficialFleetMember member) {
    if (!member.isSelf ||
        member.identityState != OfficialFleetMemberIdentityState.starBridge ||
        member.starBridgeConnected != true) {
      return member;
    }
    if (sharingAllowed == false ||
        key == 'presence.offline' ||
        key == 'presence.invisible') {
      return member.withPresence(OfficialFleetMemberPresence.offline);
    }
    if (member.runtimeExpired) {
      return member.withPresence(OfficialFleetMemberPresence.unknown);
    }
    if (sharingAllowed != true || member.sharingPaused) return member;

    // In-game presence comes from the runtime row, even with applied sharing.
    final presence = switch (key) {
      'presence.online' => OfficialFleetMemberPresence.online,
      'presence.away' => OfficialFleetMemberPresence.away,
      _ => null,
    };
    return presence == null ? member : member.withPresence(presence);
  }
}
