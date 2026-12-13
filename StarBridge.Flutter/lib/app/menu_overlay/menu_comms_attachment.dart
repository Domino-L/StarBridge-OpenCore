import '../../features/direct_messages/direct_messages_module.dart';
import 'menu_conversation_snapshot.dart';
import 'menu_overlay_text.dart';

/// The one line the menu shows for a message attachment. Community invitations
/// keep their title and summary; SCM Core order cards show the order summary,
/// or say the order is not visible. No targets, codes, URLs or action grants.
Object menuCommsAttachmentDetail(DirectMessage message) {
  if (message.communityInvitation case final invitation?) {
    return menuChatText('${invitation.title}\n${invitation.summary}', 512);
  }
  return switch (message.attachment) {
    'trade_order' when message.tradeContext != null => menuChatText(
      message.tradeContext!.summary,
      512,
    ),
    'trade_order' || 'trade_unavailable' => const MenuOverlayText(
      'menu.overlay.comms.orderUnavailable',
    ),
    _ => '',
  };
}
