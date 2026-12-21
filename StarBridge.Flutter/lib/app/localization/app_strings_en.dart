import 'page_state_strings.dart';
import 'account_header_strings.dart';
import 'leaderboard_strings.dart';
import 'points_strings.dart';
import 'menu_overlay_strings.dart';
import 'room_tag_strings.dart';
import 'community_tag_strings.dart';
import 'general_settings_strings.dart';
import 'notification_settings_strings.dart';
import 'notification_audio_strings.dart';
import 'profile_settings_strings.dart';
import 'official_fleet_strings.dart';
import 'official_fleet_rally_strings.dart';
import 'organization_activity_strings_en.dart';
import 'party_rooms_strings.dart';
import 'friends_strings.dart';
import 'communities_strings.dart';
import 'settings_capability_strings.dart';
import 'sync_privacy_strings.dart';
import 'local_privacy_strings.dart';
import 'privacy_scope_settings_strings.dart';
import 'legacy_migration_strings.dart';
import 'local_profile_strings.dart';
import 'startup_strings.dart';
import 'account_migration_strings.dart';
import 'gameplay_time_strings.dart';
import 'journal_strings.dart';
import 'local_records_strings.dart';
import 'game_log_strings.dart';
import 'help_support_strings.dart';
import 'overlay_settings_strings.dart';
import 'home_strings.dart';
import 'handle_mismatch_strings.dart';
import 'game_identity_strings.dart';
import 'achievements_strings.dart';
import 'exec_hangar_strings.dart';
import 'key_bindings_strings.dart';
import 'catalog_strings.dart';
import 'mission_records_strings.dart';
import 'contract_collaboration_strings.dart';
import 'terminal_strings.dart';
import 'social_spaces_strings.dart';
import 'lobby_strings.dart';

const englishAppStrings = <String, String>{
  'updates.auto.title': 'Automatic updates',
  'updates.auto.description': 'When off, updates will no longer download or install automatically. You can still check manually.',
  'updates.auto.failed':
      'Could not read or save automatic update settings. Please retry.',
  'updates.auto.retry': 'Retry',
  'updates.notice.updated': 'Updated to {version}',
  'updates.notice.rollback':
      '{from} could not start correctly. Restored {version}.',
  'updates.notice.history': 'View release history',
  'updates.notice.gotIt': 'Got it',
  'updates.notice.close': 'Close',
  ...pageStateEn,
  ...leaderboardEn,
  ...spacesEn,
  ...lobbyEn,
  ...pointsEn,
  ...menuOverlayEn,
  'account.error.compatibilityProofRejected':
      'The linking proof is invalid or expired. Start account linking again.',
  'account.legacyLogin.retired':
      'This legacy account has moved to SCM. Sign in with your SCM account.',
  ...execHangarEn,
  ...keyBindingsEn,
  ...catalogEn,
  ...missionRecordsEn,
  ...contractCollaborationEn,
  ...terminalEn,
  ...achievementsEn,
  ...handleMismatchEn,
  ...gameIdentityEn,
  'app.name': 'SCM StarBridge',
  'navigation.home': 'Home',
  'navigation.home.description': 'Current state and next steps',
  'navigation.rooms': 'Rooms',
  'navigation.rooms.description': 'Casual matchmaking and instant play',
  'navigation.operations': 'Operations',
  'navigation.operations.description':
      'Planned organization and fleet work (coming soon)',
  'navigation.officialFleet': 'Main fleet',
  'navigation.officialFleet.description': 'RSI main fleet workspace',
  'navigation.marketplace': 'Marketplace',
  'navigation.marketplace.description': 'Items and public market listings',
  'navigation.communities': 'Communities',
  'navigation.communities.description': 'Long-term cross-fleet organizations',
  'navigation.hangar': 'My Hangar',
  'navigation.hangar.description': 'Ships, loadouts, and sharing',
  'navigation.overlay': 'Overlay',
  'navigation.overlay.description': 'In-game info sources and layout',
  'navigation.tools': 'Tools',
  'navigation.tools.description': 'Countdowns, calculators and reference tools',
  'navigation.settings': 'Settings',
  'navigation.settings.description': 'Appearance, language, and preferences',
  'navigation.friends': 'Friends',
  'navigation.friends.description': 'Friend status and friend requests',
  'navigation.messages': 'Messages',
  'navigation.messages.description':
      'Direct messages, requests, and unread messages',
  'navigation.notifications': 'Notifications',
  'navigation.notifications.description': 'System and collaboration updates',
  'navigation.account': 'Account',
  'navigation.account.description': 'Identity and profile',
  'navigation.profile': 'Profile',
  'navigation.profile.description': 'Public identity and profile showcase',
  'navigation.achievements': 'Achievements',
  'navigation.achievements.description':
      'Your collection and journey through the stars',
  'navigation.personal': 'Personal',
  'navigation.collapse': 'Collapse sidebar',
  'settings.sidebarHoverPeek': 'Expand sidebar on hover',
  'navigation.expand': 'Expand sidebar',
  'common.text.expand': 'Show full text',
  'common.text.collapse': 'Show less',
  'navigation.collapse.narrow':
      'The window is narrow, so the sidebar stays collapsed',
  'deferredFeature.title': 'Coming soon',
  'comingSoon.body':
      '{feature} is in development and will appear here when it launches.',
  'comingSoon.section': '{feature} is coming soon.',
  'deferredFeature.marketplace.body': 'Trading and services are in development and will appear here when they launch.',
  'deferredFeature.tools.body': 'Personal utilities are in development and will appear here when they launch.',
  'top.overlayScene': 'Overlay info source',
  'top.friends': 'Friends',
  'top.notifications': 'Notifications',
  'top.account': 'Account',
  'exampleScene.open': 'Open example scene',
  'exampleScene.compact': 'Example',
  'exampleScene.exit': 'Exit example',
  'exampleScene.notice.title': 'Example scene is active',
  'exampleScene.notice.body': 'Demo accounts and sample data are shown only for interface review. Real accounts are not read or changed.',
  ...englishProfileSettingsStrings,
  ...englishGeneralSettingsStrings,
  ...englishNotificationSettingsStrings,
  ...audioEn,
  ...englishSettingsCapabilityStrings,
  ...englishSyncPrivacyStrings,
  ...englishLocalPrivacyStrings,
  ...englishPrivacyScopeSettingsStrings,
  ...englishOfficialFleetStrings,
  ...englishOfficialFleetRallyStrings,
  ...englishOrganizationActivityStrings,
  ...englishPartyRoomsStrings,
  ...englishRoomTagStrings,
  ...englishCommunityTagStrings,
  ...friendsEn,
  ...communitiesEn,
  ...englishLegacyMigrationStrings,
  ...englishLocalProfileStrings,
  ...englishStartupStrings,
  ...gameplayTimeEn,
  ...localRecordsEnglish,
  ...journalEnglish,
  ...accountMigrationEn,
  ...gameLogEn,
  ...accountHeaderEn,
  ...helpSupportEnUs,
  ...overlaySettingsEn,
  ...homeEn,
  'account.notSignedIn': 'Not signed in',
  'account.menu.signedOutNote': 'Sign in to show your profile, friends and notifications. Other tools work signed out.',
  'account.menu.recoveringNote':
      'Your account connection is recovering; switch once it is back.',
  'account.menu.invisibleNote':
      'Friends see you offline; you can still send and receive messages.',
  'account.menu.onlineNote': 'In game shows automatically; no need to switch.',
  'account.connectionPending': 'Account unconfirmed',
  'account.offlineMode': 'Offline',
  'account.loading': 'Reading account state…',
  'account.menu.signingIn': 'Signing in in your browser…',
  'account.menu.signingOut': 'Signing out…',
  'account.menu.signedOutStatus':
      'Not signed in · Friends, chat and more after sign-in',
  'account.signedOut.title': 'Continue with your SCM account',
  'account.signedOut.body': 'Sign in in your system browser. Your password never passes through StarBridge.',
  'account.credentialUnavailable.title': 'SCM is temporarily unavailable',
  'account.credentialUnavailable.body': 'Your sign-in credential is still stored securely on this PC, but StarBridge cannot reach SCM right now. The credential will not be deleted, and the old account will not be enabled automatically.',
  'account.credentialUnavailable.retry': 'Check connection again',
  'account.credentialUnavailable.checking':
      'Checking the SCM connection again…',
  'account.reauthorization.title': 'Reconnect your SCM account',
  'account.reauthorization.body': 'SCM rejected or revoked the previous credential stored on this PC. StarBridge stopped using the invalid credential; account data and sensitive actions remain paused until you authorize again.',
  'account.reauthorization.action': 'Reconnect SCM account',
  'account.login.action': 'Sign in with SCM',
  'account.login.menu': 'Sign in',
  'account.login.waiting': 'Complete authorization in your browser. StarBridge will continue when you return.',
  'account.login.cancel': 'Cancel sign-in',
  'account.accountChanged.restart': 'Your account details changed. Restart StarBridge.',
  'account.login.cancelling': 'Cancelling sign-in…',
  'account.login.cancelled':
      'Sign-in was cancelled. You can retry at any time.',
  'account.login.success': 'Your SCM account is connected.',
  'account.login.loading': 'Authorized. Loading your account details…',
  'account.login.stage.authorize': 'Authorize',
  'account.login.stage.loading': 'Load details',
  'account.login.stage.done': 'Signed in',
  'account.action.refresh': 'Refresh account profile',
  'account.action.retry': 'Retry',
  'account.value.notSet': 'Not set',
  'account.email.notShared': 'SCM did not provide an email address',
  'account.source.live': 'Profile up to date',
  'account.source.cached': 'Offline cache',
  'account.source.unavailable': 'Profile unavailable',
  'account.page.description': 'Your signed-in SCM account, game identity and account data stored on this computer.',
  'account.legacy.group': 'Old data',
  'account.legacy.refresh': 'Refresh status',
  'account.cache.short': 'Clear',
  'account.logout.short': 'Sign out',
  'account.locale.zhTW': 'Traditional Chinese (zh-TW)',
  'account.preferences.title': 'SCM profile preferences',
  'account.preferences.body': 'These preferences apply only to your SCM account. Change the app display language in General.',
  'account.preferences.locale': 'Language',
  'account.preferences.timeZone': 'Time zone',
  'account.preferences.save': 'Save changes',
  'account.preferences.draft': 'Unsaved changes are kept when switching pages and cleared when you sign out.',
  'account.preferences.discard': 'Discard changes',
  'account.preferences.saving': 'Saving…',
  'account.preferences.authorizing':
      'Complete authorization in your browser to continue saving.',
  'account.preferences.cancelled': 'Save cancelled. Your previous settings have been restored.',
  'account.preferences.readOnly':
      'Profile preferences are read-only in this version.',
  'account.action.unavailable': 'This action is not available in this version.',
  'account.cache.failed':
      'Could not clear the profile cache. Please try again.',
  'account.preferences.cachedReadOnly': 'This is an offline cached profile. Reconnect and load the current SCM profile before editing.',
  'account.preferences.noChanges': 'There are no profile changes to save.',
  'account.preferences.saved':
      'Profile preferences were saved and read back from SCM.',
  'account.locale.zhCN': 'Simplified Chinese (zh-CN)',
  'account.locale.enUS': 'English (en-US)',
  'account.identity.title': 'RSI game identity',
  'account.identity.handle': 'Verified Handle',
  'account.identity.match': 'Your RSI game identity is verified. StarBridge checks it again whenever you enter the game.',
  'account.identity.mismatch': 'The current game identity does not match the SCM account record. Actions that require game identity confirmation are paused.',
  'account.identity.awaiting': 'No identity has been recognized from the current game session. This does not unlink your verified identity.',
  'account.identity.reverify':
      'SCM requires the RSI identity to be verified again.',
  'account.identity.revoked': 'RSI identity verification was revoked.',
  'account.identity.unknown': 'RSI identity status is temporarily unavailable.',
  'account.identity.writesAllowed':
      'Your RSI account is linked; related actions are available.',
  'account.identity.writesBlocked': 'Actions that require game identity confirmation are paused. Profile viewing and local features remain available.',
  'account.session.title': 'This computer',
  'account.session.body': 'The cache contains only profile details that can be displayed. Sign-in credentials and permission information are not stored.',
  'account.cache.clear': 'Clear profile cache',
  'account.cache.clearing': 'Clearing cache…',
  'account.cache.cleared':
      'The local profile cache for this account was cleared.',
  'account.logout.action': 'Sign out',
  'draft.exit.saveFailed':
      'Drafts could not be saved. Please retry, or choose Quit anyway.',
  'draft.exit.saving': 'Saving drafts…',
  'draft.exit.quitAnyway': 'Quit anyway',
  'account.logout.signingOut': 'Signing out…',
  'account.logout.success': 'You are fully signed out of SCM.',
  'account.compatibility.title': 'Legacy data compatibility',
  'account.recovery.title': 'Recover legacy account password',
  'account.legacyLogin.title': 'Legacy StarBridge sign-in',
  'account.legacyLogin.body': 'Sign in with your existing email and password. Sign-in credentials are encrypted on this device; your password is not saved.',
  'account.legacySession.status': 'Legacy account signed in',
  'account.legacySession.body': 'You are using your existing StarBridge account. SCM authorization is optional and separate.',
  'account.legacySession.scmFailed': 'SCM authorization did not complete. Your existing account remains signed in. You can try authorizing again when needed.',
  'account.legacySession.unavailable': 'Unable to verify this session right now. Your credentials are retained. Try refreshing later.',
  'account.legacySession.refresh': 'Refresh account status',
  'account.legacyLogin.password': 'Legacy password',
  'account.legacyLogin.submit': 'Sign in to legacy account',
  'account.legacyLogin.skip': 'Continue browsing',
  'account.legacyLogin.retry': 'Try again later',
  'account.legacyLogin.verified':
      'Legacy account verified and credentials saved securely.',
  'account.legacyLogin.rejected':
      'Incorrect email or password. Check them and try again.',
  'account.legacyLogin.invalidInput': 'Enter your legacy email and password.',
  'account.legacyLogin.scmRequired': 'This legacy account is linked. Sign in with your SCM account to continue using your existing data.',
  'account.legacyLogin.throttled':
      'Too many attempts. Wait for the countdown before trying again.',
  'account.legacyLogin.unavailable':
      'Unable to confirm sign-in. Try again later.',
  'account.legacyLogin.storageUnavailable': 'Account verified, but credentials could not be saved. Check local storage and try again.',
  'account.legacyLogin.busy':
      'Another account operation is in progress. Try again shortly.',
  'account.legacyLogin.sessionChanged': 'Account status changed. Close this window and check the current account.',
  'account.legacyLogin.cancelled':
      'Stopped waiting. Credentials already saved are not removed.',
  'account.recovery.body': 'Reset only your old StarBridge password, not your SCM password. Use the email registered to your legacy account.',
  'account.recovery.email': 'Legacy account email',
  'account.recovery.send': 'Send verification code',
  'account.recovery.resend': 'Send again',
  'account.recovery.code': 'Six-digit email code',
  'account.recovery.password': 'New password',
  'account.recovery.passwordHint': '8–128 characters',
  'account.recovery.confirmPassword': 'Repeat new password',
  'account.recovery.submit': 'Reset legacy password',
  'account.recovery.close': 'Close',
  'account.recovery.codeRequested': 'Request accepted. Check your legacy account inbox and spam folder. Verification codes are valid for 10 minutes.',
  'account.recovery.reset': 'Password reset. Use your new password next time you verify the legacy account.',
  'account.recovery.invalidEmail': 'Enter a valid legacy account email.',
  'account.recovery.invalidCode':
      'The code is incorrect or expired. Check it or request a new one.',
  'account.recovery.invalidPassword':
      'The new password must have 8–128 characters.',
  'account.recovery.commonPassword':
      'This password is too common. Choose a longer, unique password.',
  'account.recovery.mismatch': 'The passwords do not match.',
  'account.recovery.throttled':
      'Too many requests. Wait for the countdown before trying again.',
  'account.recovery.unavailable': 'The result could not be confirmed. Try again later. If you just submitted a reset, you can also try verifying the old account with your new password.',
  'account.recovery.busy': 'An operation is already in progress. Please wait.',
  'account.recovery.cancelled': 'Stopped waiting. Closing this window does not undo a submitted password reset.',
  'account.compatibility.body':
      'Check the legacy account link and compatibility service connection.',
  'account.compatibility.unavailable':
      'Legacy data compatibility has not been read yet.',
  'account.compatibility.unlinked': 'This SCM account is not linked to a legacy account. Registration is not available in this version.',
  'account.compatibility.linkedRelayPending': 'The old account is linked, but legacy fleets, friends, chat, and other data channels are not connected yet.',
  'account.compatibility.ready':
      'The legacy account session has been verified.',
  'account.compatibility.refreshAction': 'Refresh compatibility status',
  'account.compatibility.relayUnavailable': 'The old account is linked, but the legacy data service is temporarily unavailable.',
  'account.compatibility.authorizationRequired': 'The legacy data service rejected the current SCM authorization. Sign in again and retry.',
  'account.compatibility.accountMismatch': 'The SCM-linked identity does not match the legacy account, so data access was blocked.',
  'account.compatibility.unknown':
      'The legacy-data link could not be confirmed. Refresh and try again.',
  'account.compatibility.retryAction': 'Retry legacy connection',
  'account.compatibility.savedCredential': 'A protected migration credential is available on this PC. It will be removed after a successful link.',
  'account.compatibility.continueSaved': 'Continue legacy-data link',
  'account.compatibility.verifyManually': 'Verify with account password',
  'account.compatibility.linkAction': 'Link old account',
  'account.compatibility.createAction': 'Create compatibility profile',
  'account.compatibility.cancel': 'Cancel current operation',
  'account.compatibility.cancelling': 'Cancelling…',
  'account.compatibility.cancelled': 'Stopped waiting. If the link was already submitted, refresh to check its status.',
  'account.compatibility.linked':
      'The old account is linked and SCM confirmed the result.',
  'account.compatibility.created':
      'The compatibility profile was created and SCM confirmed the result.',
  'account.compatibility.dialog.title': 'Link an old StarBridge account',
  'account.compatibility.dialog.body': 'Verify an existing account and link it to your current SCM account. Browser authorization may follow. These credentials will not be saved.',
  'account.compatibility.dialog.accountName': 'Old account name or email',
  'account.compatibility.dialog.password': 'Old account password',
  'account.compatibility.dialog.required': 'This field is required',
  'account.compatibility.dialog.security': 'The password is used only for this check. The local service sends it and never saves or logs it.',
  'account.compatibility.dialog.cancel': 'Cancel',
  'account.compatibility.dialog.submit': 'Verify and link',
  'account.compatibility.dialog.close': 'Close account-link window',
  'account.compatibility.createDialog.title':
      'Create a legacy compatibility profile?',
  'account.compatibility.createDialog.body': 'New users need this internal profile for legacy fleet, friend, and chat capabilities. It cannot recover any old-account history.',
  'account.compatibility.createDialog.confirm': 'Create compatibility profile',
  'account.error.hostUnavailable': 'The local account service is temporarily unavailable, so account state cannot be read.',
  'account.error.overseasRouteUnreachable': 'SCM could not connect over the overseas route. If you are in mainland China, turn off your proxy or game accelerator, select Automatic or Mainland China under Settings › SCM route, then select Detect route again.',
  'account.error.domesticRouteUnreachable': 'The mainland China route could not connect. In Settings › SCM route, switch to Automatic or Overseas and try again.',
  'settings.scmRoute.domestic': 'Mainland China',
  'settings.scmRoute.checking': 'Checking the route…',
  'settings.scmRoute.redetect': 'Detect route again',
  'settings.scmRoute.detecting': 'Detecting the route…',
  'settings.scmRoute.detectedDomestic': 'Detected route: Mainland China.',
  'settings.scmRoute.detectedDomesticUnavailable': 'You’re in Mainland China, but the Mainland China route is temporarily unreachable, so the overseas route is selected.',
  'settings.scmRoute.detectedOverseas': 'Detected route: Overseas.',
  'settings.scmRoute.detectedUnknown':
      'Your region could not be detected. Try again shortly.',
  'settings.scmRoute.unknownOverseas':
      'Your region could not be detected. The overseas route still applies.',
  'settings.scmRoute.redetectFailed':
      'Could not detect the route again. Try again.',
  'settings.scmRoute.loginBusy':
      'Wait for sign-in to finish before detecting the route again.',
  'settings.scmRoute.noRestart': 'No restart is needed.',
  'settings.scmRoute.fixedDomestic': 'Mainland China mode is selected.',
  'settings.scmRoute.fixedOverseas': 'Overseas mode is selected.',
  'account.error.credentialTemporarilyUnavailable':
      "Sign-in data on this computer can't be read right now. Try again later.",
  'account.error.networkInterrupted': "The connection was interrupted and sign-in didn't finish. If an accelerator or proxy is on, check it and try again.",
  'account.error.loginRouteSwitchedRestart':
      "This route couldn't connect, so the other route will be used. Restart StarBridge and sign in again.",
  'account.error.onlineSetupFailed': 'Online features could not be enabled after sign-in. You can use local features and retry later.',
  'account.error.loginContextChanged':
      'Your account changed while signing in. Sign in again.',
  'account.error.authorizationExpired': 'Authorization expired. Sign in again.',
  'account.error.authorizationIncomplete':
      'The authorization result was incomplete. Sign in again.',
  'account.error.timeout':
      'The operation timed out. Refresh the status and try again.',
  'account.error.sessionChanged':
      'The account session changed, so the old result was discarded.',
  'account.error.environmentNotEnabled': 'This client currently supports only the local integration environment and cannot connect to the production SCM website yet.',
  'account.error.reauthorizationRequired':
      'The SCM session must be authorized again.',
  'account.error.logoutIncomplete': 'Sign-out did not finish: the saved sign-in on this PC could not be removed. Try again.',
  'account.error.writeForbidden':
      'This account cannot edit profile preferences.',
  'account.error.profileReadForbidden': 'Access to this account profile was denied. Check your account authorization.',
  'account.login.browserFallback': "The browser could not open automatically. Copy the link below and open it in any browser to finish signing in.",
  'account.login.copyLink': "Copy link",
  'account.login.linkCopied': "Copied",
  'account.error.writeUnavailable': 'SCM is temporarily unreachable. Your profile has not been saved. Check your connection and try again.',
  'account.error.writeConflict':
      'The profile changed elsewhere. Reload it before saving again.',
  'account.error.directoryUnavailable': 'The SCM time-zone directory is unavailable. No profile fields were changed.',
  'account.error.invalidResponse': 'The local account service returned incompatible profile data. Processing stopped safely.',
  'account.error.writeRejected':
      'The profile change is invalid and was not sent.',
  'account.error.localMode': 'Available after sign-in',
  'profile.publicRsi.mutualFriends': 'Mutual friends',
  'profile.publicRsi.relationship': 'Friend status',
  'account.error.unavailable':
      'Account data is temporarily unavailable. Please try again.',
  'account.error.compatibilityUnavailable':
      'Legacy data compatibility is temporarily unavailable.',
  'account.error.compatibilityWriteUnavailable': 'The legacy-data operation could not be completed. An unknown result was not treated as success.',
  'account.error.legacyProofUnavailable': 'Legacy account verification is unavailable (503). No link was submitted and your SCM sign-in is unchanged. Try again later; contact support if this continues.',
  'account.error.compatibilityConflict': 'This SCM account or old account already has another link and cannot be linked. Sign in with the originally linked account.',
  'account.error.compatibilityExistingLinkMismatch': 'This SCM account already has a different old-account link. Check the account before continuing.',
  'account.error.legacyCredentialsRequired': 'No migration credential is available. Enter the old account name or email and password.',
  'account.error.legacyCredentialsRejected':
      'The old account name or password was rejected. No link was created.',
  'account.error.operationNotInProgress':
      'There is no account operation to cancel.',
  'overlay.scene.default': 'Default info source',
  'overlay.scene.room': 'Room info',
  'overlay.scene.operation': 'Operation info',
  'overlay.hostUnavailable': 'The local service is not connected',
  'overlay.capabilityUnavailable': 'This info source is coming soon',
  'status.host': 'Host',
  'status.game': 'Game',
  'status.identity': 'Identity',
  'status.network': 'Network',
  'status.connected': 'Connected',
  'status.disconnected': 'Disconnected',
  'status.notRunning': 'Not running',
  'status.unconfirmed': 'Unconfirmed',
  'status.confirmed': 'Confirmed',
  'status.waitingForHost': 'Waiting for Host',
  'status.normal': 'Normal',
  'presence.online': 'App online',
  'presence.away': 'Away',
  'presence.inGame': 'In game',
  'presence.notInGame': 'Game not running',
  'presence.gameUnknown': 'Game status unknown',
  'presence.unknown': 'Connection unconfirmed',
  'presence.offline': 'Offline',
  'sync.current': 'Current',
  'sync.hostUnavailable': 'Waiting for Host sync',
  'sync.cached': 'Using offline cache',
  'sync.issue': 'Sync needs attention',
  'connection.host.disconnected.title': 'Client connection interrupted',
  'connection.host.disconnected.detail':
      'The local service is unavailable. Reconnecting automatically.',
  'connection.account.unavailable.title': 'Cannot reach the server',
  'connection.account.unavailable.detail':
      'Online features are unavailable. Local features remain usable.',
  'connection.account.reauthorize.title': 'SCM sign-in needs attention',
  'connection.account.reauthorize.detail':
      'Sign in again to continue syncing account and fleet data.',
  'connection.account.cached.title': 'Using offline data',
  'connection.account.cached.detail':
      'The latest SCM data will load after the connection recovers.',
  'connection.account.limited.title': 'Some synchronization is unavailable',
  'connection.account.limited.detail': 'The operation did not finish. Existing data is preserved and can be retried.',
  'connection.account.actionFailed.title': 'Account action needs attention',
  'connection.account.readSlow.title': 'Account status is taking too long',
  'connection.account.readSlow.detail': 'The account service is not responding. You can sign in now or retry later.',
  'connection.relay.unavailable.title': 'Legacy data service unavailable',
  'connection.relay.unavailable.detail': 'Your SCM account and migrated features remain available. Legacy data and online collaboration are temporarily unavailable.',
  'connection.action.retryNow': 'Retry now',
  'connection.action.retrying': 'Retrying…',
  'window.minimize': 'Minimize',
  'window.openInMain': 'Open in main window',
  'window.maximize': 'Maximize',
  'window.restore': 'Restore',
  'window.close': 'Close',
  'window.closeFirstUse': 'Save progress and close',
  'window.closeNamed': 'Close {title} window',
  'socialWindow.chatTitle': 'Chat',
  'socialWindow.actionUnconfirmed':
      'Action not confirmed. Refresh the list to check, then try again.',
  'socialWindow.actionFailed':
      "Couldn't finish the action. Reopen the window to check.",
  'socialWindow.unavailable': 'The window could not open. Try again shortly.',
  'socialWindow.chatSignInRequired': 'Sign in to chat',
  'socialWindow.signInRequired':
      'Available after sign-in. Other tools still work.',
  'socialWindow.windowsOnly': 'Separate windows are only on Windows.',
  'friendsWindow.openRecentChat': 'Open recent chats',
  'account.login.copyDiagnostics': 'Copy diagnostic info',
  'account.login.diagnosticsCopied': 'Copied. You can paste it to us directly.',
  'account.login.diagnosticsFailed': "Couldn't read the diagnostic info",
};
