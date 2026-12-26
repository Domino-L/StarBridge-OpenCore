import '../bridge/activity_protocol.dart';
import '../bridge/activity_scope_handoff.dart';
import 'menu_bridge_request_policy.dart';

// The names the menu relay lets through, offers or cancels (split out of
// menu_bridge_relay.dart; unchanged).

/// The organization page as in the client: reads, chat, and the management
/// writes the scheduler approved 11-05. What is irreversible for the whole
/// organization, opens a Windows file dialog over the game, changes overlay
/// presets or refreshes RSI data stays in the client ([menuRelayClientOnly]).
const menuRelayCommunityRequests = {
  activityScopeMethod,
  ...activityScopedReads,
  ...activityScopedWrites,
  ...menuRelayCommunitySpecificRequests,
};
const menuRelayCommunitySpecificRequests = {
  'communities.read',
  'communities.readTransient',
  'communities.workspace',
  'communities.profile',
  'communities.roles',
  'communities.logs',
  'communities.admissions',
  'communities.invitationOutbox',
  'communities.previewInvite',
  'communities.memberPersonalProfile',
  'communities.announcements',
  'communities.announcementDetail',
  'communities.chat',
  'communities.chatDetail',
  'communities.sendChat',
  'communities.markChatRead',
  'communities.media',
  'communities.memberAvatars',
  'communities.logo',
  'communities.wideImage',
  'communities.hangarSharing',
  'communities.saveHangarSharing',
  'communities.saveProfile',
  'communities.saveRoles',
  'communities.memberRole',
  'communities.saveMemberRole',
  'communities.memberRemoval',
  'communities.removeMember',
  'communities.manageAdmissions',
  'communities.manageAnnouncements',
  'communities.sendInvite',
  'communities.resumeInvite',
  'communities.acceptInvite',
  'communities.execute',
  'communities.deleteLog',
  'officialFleet.read',
  'officialFleet.readMemberRoles',
  'officialFleet.readRoleTemplates',
  'officialFleet.readRoleTemplateOutcome',
  'officialFleet.readRankPolicy',
  'officialFleet.readGovernanceAudit',
  'officialFleet.assignRole',
  'officialFleet.revokeRole',
  'officialFleet.updateRolePermissions',
  'officialFleet.writeRankPolicy',
  'officialFleet.manageRoleTemplates',
};

/// Offered to the pages so their buttons look as in the client, but never
/// relayed: the menu answers them with "do this in the client".
const menuRelayClientOnly = {
  'communities.create',
  'communities.creationOptions',
  'communities.disband',
  'communities.disbandPreview',
  'communities.transferOwnership',
  'communities.ownershipTransfer',
  'communities.leaveWithSuccessor',
  'communities.ownershipExit',
  'communities.pickLogo',
  'communities.pickWideImage',
  'communities.cropLogo',
  'communities.cropWideImage',
  'communities.clearLogo',
  'communities.clearWideImage',
  'overlay.getWorkspace',
  'overlay.updateWorkspace',
  'account.refreshRsiData',
  'officialFleet.governance.activate',
  'officialFleet.governance.revokeActivation',
};
const menuRelayRequests = {
  'wallpapers.imageStatus',
  // D346 A: the menu's default-browser window choice. Device-local and
  // account-free; the Host validates every field.
  'applicationPreferences.menu.externalBrowser.get',
  'applicationPreferences.menu.externalBrowser.update',
  ...menuHallRequests,
  ...menuFleetRequests,
  activityPermissionRead,
  activityPermissionSave,
  ...menuRelayCommunitySpecificRequests,
  ...menuRelaySpaceRequests,
};

/// C6: the client's groups and rooms page (SCM Core). Management writes stay
/// in the main window: the page greys them out and the relay refuses them.
const menuRelaySpaceRequests = {
  'socialSpaces.read',
  'socialSpaces.write',
  // D434: the lobby lists and joins in the menu too. Its listing (read and
  // write) is the owner's management and is not relayed.
  'roomLobby.discover',
  'roomLobby.join',
};
const menuRelaySpaceClientOnly = {
  'create',
  'update',
  'close',
  'transfer',
  'remove',
  'invite',
};
const menuRelayCapabilities = {
  ...menuRelayRequests,
  'applicationPreferences.menu.externalBrowser',
  activityEventsCapability,
  'socialSpaces.core',
  'roomLobby.core',
  ...menuRelayClientOnly,
  'communities.commands',
  'communities.invites',
  'overlay.presetSharing',
  'imageCache.resources.v1',
  'officialFleet.deferredProfile',
  'officialFleet.runtimeMembers',
  'officialFleet.connectedMembers',
  'officialFleet.communication.authorIdentities',
  'officialFleet.communication.previewAuthors',
  'officialFleet.communication.chatAuthorRenewal',
  'communities.chatAuthorRenewal',
  'communities.announcementsChanged',
  'communities.mediaChanged',
  'communities.shipsChanged',
};
const menuRelayEvents = {
  activityInvalidatedEvent,
  activityConnectionEvent,
  'socialSpaces.changed',
  'marketplace.changed',
  'marketplace.chatPushed',
  'marketplace.realtime',
  // Signal only (its body is dropped below): the menu rereads its hall copy.
  'marketplace.preferencesChanged',
  'account.changed',
  'account.avatarChanged',
  'account.presentationChanged',
  'hangarReader.changed',
  'bootstrap.invalidated',
};

/// Names that only read (images included), cancelled when the menu hides.
/// Anything that may write is left to finish, so a done write never reads
/// as a failure; a name missing here only keeps running as before.
const menuRelayReadOnly = {
  ...activityScopedReads,
  'socialSpaces.read',
  'roomLobby.discover',
  'account.getCurrent',
  'marketplace.read',
  'marketplace.records',
  'tradeProfile.read',
  'imageCache.open',
  'imageCache.read',
  'imageCache.beginWrite',
  'imageCache.append',
  'imageCache.commit',
  'imageCache.reject',
  'imageCache.close',
  'officialFleet.getCurrent',
  'officialFleet.getIdentity',
  'officialFleet.getPublicProfile',
  'officialFleet.getMembers',
  'officialFleet.getRuntimeMembers',
  'officialFleet.getConnectedMembers',
  'officialFleet.waitConnectedActivity',
  'officialFleet.ships',
  'officialFleet.shipImage',
  'officialFleet.shipImageReportStatus',
  'officialFleet.hangarSharing',
  'officialFleet.hangarSharingPage',
  'officialFleet.readGovernanceContext',
  'officialFleet.readAnnouncementEditor',
  'officialFleet.readAnnouncementOutcome',
  'officialFleet.read',
  'officialFleet.readMemberRoles',
  'officialFleet.readRoleTemplates',
  'officialFleet.readRoleTemplateOutcome',
  'officialFleet.readRankPolicy',
  'officialFleet.readGovernanceAudit',
  'communities.ships',
  'communities.shipImage',
  'communities.read',
  'communities.readTransient',
  'communities.workspace',
  'communities.profile',
  'communities.roles',
  'communities.logs',
  'communities.admissions',
  'communities.invitationOutbox',
  'communities.previewInvite',
  'communities.memberPersonalProfile',
  'communities.announcements',
  'communities.announcementDetail',
  'communities.chat',
  'communities.chatDetail',
  'communities.media',
  'communities.memberAvatars',
  'communities.logo',
  'communities.wideImage',
  'communities.hangarSharing',
  'communities.memberRole',
  'communities.memberRemoval',
};

/// A profile save that sets or clears the logo, banner or background image
/// is done in the client too (like `communities.pickLogo`), though its name
/// is relayed for the rest of the profile.
bool menuRelayChangesImages(String name, Map<String, Object?> payload) {
  if (name != 'communities.saveProfile') return false;
  final changes = payload['changes'];
  if (changes is! Map) return false;
  return changes.entries.any(
    (entry) =>
        const {
          'logoImageData',
          'bannerImageData',
          'backgroundImageData',
        }.contains(entry.key) ||
        const {
              'clearLogoImage',
              'clearBannerImage',
              'clearBackgroundImage',
            }.contains(entry.key) &&
            entry.value != false,
  );
}
