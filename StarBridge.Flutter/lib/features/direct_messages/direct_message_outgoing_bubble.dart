import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/chat_bubble_skin.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/user_interaction.dart';
import 'chat_message_bubble.dart';
import 'direct_message_send_queue.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import 'outgoing_message_link.dart';

export 'outgoing_message_link.dart' show OutgoingMessageLink;

/// A2 (2026-10-21 user choice): an own message before history returns it.
/// The bubble is the normal outgoing bubble; only the time slot changes: a
/// small clock while sending, "发送失败 · 重试" plus a danger alert beside the
/// bubble when it failed. The text stays until it is sent or retried.
class DirectOutgoingBubble extends StatelessWidget {
  const DirectOutgoingBubble({
    required this.message,
    required this.time,
    required this.onRetry,
    this.avatar,
    this.userTarget,
    this.senderRef,
    this.motionId,
    this.continued = false,
    super.key,
  });
  final DirectOutgoing message;
  final String time;
  final VoidCallback? onRetry;
  final String? avatar;
  final UserTarget? userTarget;
  final String? senderRef;
  final Object? motionId;
  final bool continued;

  @override
  Widget build(BuildContext context) => OutgoingMessageBubble(
    id: message.id,
    state: message.state,
    sentAt: message.time,
    time: time,
    onRetry: onRetry,
    avatar: avatar,
    userTarget: userTarget,
    senderRef: senderRef,
    motionId: motionId,
    continued: continued,
    privateConversation: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          message.text,
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
        if (message.order case final order?) Text(order.summary),
      ],
    ),
  );
}

/// Own-message presentation before history confirms the send. Custom
/// failure actions replace retry when only checking or dismissal is safe.
class OutgoingMessageBubble extends StatelessWidget {
  const OutgoingMessageBubble({
    required this.id,
    required this.state,
    required this.child,
    required this.onRetry,
    this.time = '',
    this.sentAt,
    this.sender,
    this.avatar,
    this.userTarget,
    this.senderRef,
    this.motionId,
    this.continued = false,
    this.privateConversation = false,
    this.failureMessage,
    this.failureActions,
    this.avatarWidget,
    this.menuSkin,
    this.menuLayout = false,
    this.compact = false,
    super.key,
  });
  final String id;
  final DirectOutgoingState state;
  final Widget child;
  final VoidCallback? onRetry;
  final String time;
  final DateTime? sentAt;

  /// The own-name label; private messages say 我 (`direct.me`).
  final String? sender;
  final String? avatar;
  final UserTarget? userTarget;
  final String? senderRef;
  final Object? motionId;
  final bool continued, privateConversation;
  final String? failureMessage;
  final List<Widget>? failureActions;
  final Widget? avatarWidget;
  final ChatBubbleSkin? menuSkin;
  final bool menuLayout, compact;

  @override
  Widget build(BuildContext context) {
    String t(String key) => AppStrings.of(context).text('direct.$key');
    final colors = context.tokens.colors;
    final small = Theme.of(context).textTheme.bodySmall;
    final Widget? timeLabel = switch (state) {
      DirectOutgoingState.sending => Semantics(
        key: ValueKey('chat-send-pending-$id'),
        label: t('send.pendingTip'),
        child: StandardIcon(
          StandardIconSemantic.schedule,
          size: 12,
          color: colors.textSecondary,
        ),
      ),
      DirectOutgoingState.failed => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            failureMessage ?? t('send.failed'),
            style: small?.copyWith(color: colors.danger),
          ),
          for (final action
              in failureActions ??
                  [
                    if (onRetry != null)
                      OutgoingMessageLink(
                        t('send.retry'),
                        onRetry,
                        ValueKey('chat-send-retry-$id'),
                      ),
                  ]) ...[Text(' · ', style: small), action],
        ],
      ),
      DirectOutgoingState.confirmed => null,
    };
    final warning = StandardIcon(
      StandardIconSemantic.warningAmber,
      size: 16,
      color: colors.danger,
    );
    final alertKey = ValueKey('chat-send-alert-$id');
    final bubble = ChatBubbleSkinBinding(
      senderRef: senderRef,
      builder: (context, skin) => ChatMessageBubble(
        skin: menuLayout ? menuSkin : skin,
        legacyLayout: menuLayout,
        compact: compact,
        avatarWidget: avatarWidget,
        motionId: motionId,
        sentAt: sentAt,
        unconfirmed: state != DirectOutgoingState.confirmed,
        privateConversation: privateConversation,
        continued: continued,
        incoming: false,
        sender: sender ?? t('me'),
        time: time,
        avatar: avatar,
        allowProfileUrl: true,
        userTarget: userTarget,
        timeLabel: timeLabel,
        sideAlert: state != DirectOutgoingState.failed
            ? null
            : onRetry != null
            ? StarBridgeIconAction(
                controlKey: alertKey,
                label: t('send.failedTip'),
                constraints: const BoxConstraints.tightFor(
                  width: 20,
                  height: 20,
                ),
                padding: EdgeInsets.zero,
                onActivate: (_) => onRetry?.call(),
                icon: warning,
              )
            : failureActions == null
            ? null
            : SizedBox.square(
                key: alertKey,
                dimension: 20,
                child: Center(child: warning),
              ),
        child: child,
      ),
    );
    return state == DirectOutgoingState.failed
        ? OutgoingLinkTargets(child: bubble)
        : bubble;
  }
}
