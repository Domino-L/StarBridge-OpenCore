import '../../features/communities/communities_module.dart';
import '../../features/communities/community_invite_flow.dart';
import '../../features/communities/community_invite_port.dart';
import '../../features/game_log/game_telemetry_port.dart';
import '../../features/home/home_live_data.dart';
import '../../features/party_rooms/bridge_party_rooms_adapter.dart';
import '../../features/party_rooms/party_rooms_feature.dart';
import '../../features/party_rooms/party_rooms_module.dart';
import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../features/social_spaces/social_spaces_page.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../feature_registry.dart';
import '../presence/manual_presence.dart';
import '../shell/chrome/shell_chrome_port.dart';
import 'app_home_data.dart';
import 'core_space_reminders.dart';

PartyRoomsPort createAppRoomsPort(
  BridgeClientSession session, {
  void Function(Object?)? onReminder,
}) => session.hostCapabilities.contains(BridgeSocialSpaces.capability)
    ? CoreSpaceReminderRoomsPort(session, onReminder: onReminder)
    : BridgePartyRoomsAdapter(session, onReminder: onReminder);

Iterable<FeatureDescriptor> createHomeAndRoomFeatures(
  HomeLiveData home,
  PartyRoomsModule rooms,
  ShellChromePort chrome,
  ManualPresenceController? presence,
  CommunitiesModule communities,
  BridgeClientSession? session, {
  GameTelemetryPort? telemetry,
}) {
  final coreSpaces =
      session?.hostCapabilities.contains(BridgeSocialSpaces.capability) == true;
  return [
    createAppHomeFeature(
      home,
      rooms,
      chrome,
      presence,
      coreSpaces: coreSpaces,
      telemetry: telemetry,
    ),
    if (coreSpaces)
      createCoreSocialSpacesFeature(session!)
    else
      createPartyRoomsFeature(
        rooms,
        openCommunityInvite: communities.port is! CommunityInvitePort
            ? null
            : (context, code) => openCommunityInvitation(
                context,
                communities,
                code,
              ),
      ),
  ];
}
