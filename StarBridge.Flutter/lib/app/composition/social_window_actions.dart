import '../../features/common/chat_receipt_scope.dart';
import '../routing/chat_window_entry.dart';
export '../../features/direct_messages/direct_messages_contract.dart'
    show Conversation;
import '../../features/social_spaces/bridge_social_spaces.dart';

import 'package:flutter/material.dart';

import '../../features/account/account_relay_features.dart';
import '../../features/account/bridge_account_safety.dart';
import '../../features/account/account_safety_dialog.dart';
import '../../features/communities/community_invite_flow.dart';
import '../../features/notifications/notification_activity_route.dart';
import '../../features/points_shop/points_scope.dart';
import '../../features/settings/organization_notification_leave_guard.dart';
import '../../features/communities/community_invite_port.dart';
import '../../features/communities/community_invitation_send_dialog.dart';
import '../../features/communities/community_invitation_send_port.dart';
import '../../features/direct_messages/direct_messages_module.dart';
import '../../features/common/user_profile_page.dart';
import '../../features/common/user_interaction.dart' show UserTarget;
import '../social_windows/social_window_binding.dart';
import '../../features/chat_bubble_appearance/chat_bubble_equipment.dart';
import '../../features/chat_bubble_appearance/bridge_others_chat_bubbles.dart';
import 'account_menu_motion.dart';
import 'app_composition.dart';

bool currentInboxActivity(AppComposition composition, String route) =>
    resolveActivityInboxRoute(composition.notificationInbox.items, route) !=
    null;

Future<bool> confirmCommunityActivitySection(BuildContext _) =>
    confirmOrganizationNotificationLeave();

/// Composition owns feature wiring; shell only owns guarded navigation.
SocialWindowBinding composeSocialWindow({
  required String kind,
  required AppComposition composition,
  required BuildContext context,
  required Future<void> Function(String) navigate,
  VoidCallback? onOpeningFailed,
  required Future<void> Function(WidgetBuilder) openProfile,
}) => SocialWindowBinding(
  kind: kind,
  receiptsAllowed: () => ChatReceiptScope.canPublish(composition.manualPresence),
  receiptChanges: kind == 'messages'
      ? Listenable.merge([
          composition.manualPresence?.source,
          composition.manualPresence?.connectionMode,
        ])
      : null,
  drafts: composition.conversationDrafts,
  preferences: composition.preferences,
  messages: composition.createWindowMessagesPort(),
  groups: kind == 'messages' && composition.notificationInbox.session != null
      ? BridgeSocialSpaces(composition.notificationInbox.session!)
      : null,
  inbox: composition.notificationInbox,
  pointsShopAvailable: () => context.mounted && pointsShopAvailable(context),
  pointsShopChanges: context
      .getInheritedWidgetOfExactType<PointsScope>()
      ?.balance
      .state,
  tradeChat: kind == 'messages' ? composition.tradeChat : null,
  openOrder: kind != 'messages'
      ? null
      : (reference) async {
          if (!context.mounted) return;
          await composition.tradeChat?.openOrderDetail?.call(
            context,
            reference,
          );
        },
  account: composition.account.projection,
  resolveIssue: kind == 'messages' ? composition.resolveIssueFromMenu : null,
  bubble: kind != 'messages'
      ? null
      : () => context.mounted
            ? context
                  .getInheritedWidgetOfExactType<ChatBubbleEquipmentScope>()
                  ?.equipment
            : null,
  partnerBubble: kind != 'messages'
      ? null
      : (ref) async {
          final others =
              context.mounted && composition.account.projection.value.isSignedIn
              ? OthersChatBubblesScope.find(context)
              : null;
          if (others == null) return null;
          return (await others.read([ref]))[ref];
        },
  navigate: (route) async {
    if (!context.mounted) return;
    if (route == pointsShopRoute) {
      // This shell context sits above the shell's Actions: navigate directly.
      if (pointsShopAvailable(context)) await navigate(route);
    } else if (route == '/account-safety') {
      await showAccountSafetyDialog(
        context,
        BridgeAccountSafety(
          composition.notificationInbox.session,
          scmOnly: () =>
              relayAccountFeaturesBlocked(composition.account.projection),
        ),
      );
    } else {
      await navigate(route);
    }
  },
  onOpeningFailed: onOpeningFailed,
  openFriendsWindow: kind == 'messages' ? () => navigate('/friends') : null,
  openChatWindow: kind == 'notifications'
      ? () async {
          await composition.openChatWindow?.call(
            const OpenChatWindowIntent(trade: true),
          );
        }
      : null,
  openProfile: kind != 'messages' || composition.userInteractions == null
      ? null
      : (target) async {
          if (!context.mounted) return;
          await openProfile(
            (_) => socialUserProfile(
              composition,
              source: 'conversation',
              reference: target.ref,
              query: target.gameId,
              avatar: target.avatar,
            ),
          );
        },
  openInvite:
      kind == 'messages' && composition.communities.port is CommunityInvitePort
      ? (code) async {
          if (!context.mounted) return;
          await openCommunityInvitation(
            context,
            composition.communities,
            code,
          );
        }
      : null,
  // Read again as the account is confirmed (SCM-only accounts lose it).
  sendInviteAvailable:
      composition.communities.port is CommunityInvitationSendPort
      ? () => (composition.communities.port as CommunityInvitationSendPort)
            .invitationSendingAvailable
      : null,
  sendInviteChanges: composition.account.projection,
  sendInvite:
      kind == 'messages' &&
          composition.communities.port is CommunityInvitationSendPort
      ? (target) async {
          final chat = DirectMessagesModule(
            composition.createWindowMessagesPort(),
          );
          try {
            await chat.openFriend(target);
            if (context.mounted) {
              await sendCommunityInvitationInChat(
                context,
                composition.communities,
                chat,
              );
            }
          } finally {
            chat.dispose();
          }
        }
      : null,
);

Widget socialUserProfile(
  AppComposition composition, {
  required String source,
  required String reference,
  String? query,
  String? avatar,
}) => UserProfilePage(
  port: composition.userInteractions!,
  target: UserTarget(source, reference, query: query ?? ''),
  avatarImageData: avatar,
);

Conversation friendWindowConversation({
  required String reference,
  required String name,
  String? avatar,
  String? stableKey,
  String? presence,
  String? gameId,
}) => Conversation(
  reference,
  name,
  '',
  DateTime.now(),
  0,
  'friend',
  avatar: avatar,
  gameId: gameId ?? '',
  conversationKey: stableKey,
  presence: conversationPresence('friend', presence),
);
