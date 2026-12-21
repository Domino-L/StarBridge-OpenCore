import '../bridge/activity_protocol.dart';
import '../bridge/activity_scope_handoff.dart';

/// The trading hall's reads and writes, and its trade chat. `tradeProfile.write`
/// stays out: the contact number is edited in the client, not in the game.
const menuHallRequests = {
  'account.getCurrent',
  'marketplace.read',
  'marketplace.trade',
  'marketplace.records',
  'marketplace.contracts',
  'marketplace.warehouse',
  'marketplace.notices',
  'marketplace.listings',
  'marketplace.preferences',
  'marketplace.chat',
  'tradeProfile.read',
  'helpSupport.openScm',
  'imageCache.open',
  'imageCache.read',
  'imageCache.beginWrite',
  'imageCache.append',
  'imageCache.commit',
  'imageCache.reject',
  'imageCache.close',
};

/// The main fleet page as in the client: reads, fleet chat, and the writes the
/// scheduler approved 11-05 (roles, announcements, own hangar sharing,
/// rallies, image reports). Host and Java still check every right. The first
/// sharing choice and RSI refresh stay in the client ([clientOnly]).
const menuFleetRequests = {
  activityScopeMethod,
  activityReadMethod,
  activityReminderRead,
  activityReminderSet,
  ...activityEventWrites,
  activityPollCreate, activityPollBallot, activityPollEnd, activityPollDelete,
  'officialFleet.getCurrent',
  'officialFleet.getIdentity',
  'officialFleet.getPublicProfile',
  'officialFleet.getMembers',
  'officialFleet.getRuntimeMembers',
  'officialFleet.getConnectedMembers',
  'officialFleet.waitConnectedActivity',
  // No 'officialFleet.waitRuntimeActivity': the Host holds one such wait at
  // a time and the client's page may hold it. Without its capability the
  // menu's member list rereads every 15 s instead (CommunityActivity).
  'officialFleet.ships',
  'officialFleet.shipImage',
  'officialFleet.shipImageReportStatus',
  'officialFleet.hangarSharing',
  'officialFleet.hangarSharingPage',
  'officialFleet.readGovernanceContext',
  'officialFleet.readAnnouncementEditor',
  'officialFleet.readAnnouncementOutcome',
  'officialFleet.communication',
  'officialFleet.governanceRole',
  'officialFleet.manageAnnouncements',
  'officialFleet.saveHangarSharing',
  'officialFleet.rally',
  'officialFleet.rallyStarter',
  'officialFleet.reportShipImage',
  'communities.ships',
  'communities.shipImage',
  'communities.reportShipImage',
  'helpSupport.openRsiOrganization',
};
