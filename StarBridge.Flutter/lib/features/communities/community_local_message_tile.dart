import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../app/localization/app_strings.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/ordered_send_queue.dart';
import '../direct_messages/direct_message_outgoing_bubble.dart';
import '../direct_messages/communication_time_formatter.dart';
import 'community_chat_controller.dart';
import 'community_chat_copy.dart';
import 'community_chat_holo_effects.dart';
import 'community_chat_holo_parts.dart';
import '../common/organization_holo.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// No synthetic message references, avatar lookups, profile links or receipts.
class CommunityLocalMessageTile extends StatelessWidget {
  const CommunityLocalMessageTile({
    required CommunityLocalMessage message,
    this.avatar,
    this.senderRef,
    this.onRetry,
    this.onCheck,
    this.onRestore,
    this.composerOccupied = false,
    this.source = InteractionSource.programmatic,
    this.continued = false,
    this.newDay = false,
    this.statusLine = true,
    super.key,
    // Preserve the non-null domain constructor alongside the display-only one.
    // ignore: prefer_initializing_formals
  }) : _message = message,
       text = '',
       state = '',
       error = null,
       createdAt = null,
       menuPortrait = null,
       compact = false,
       displayId = null;

  /// A menu receives display data only, never synthetic domain request IDs.
  const CommunityLocalMessageTile.presentation({
    required this.text,
    required this.state,
    required this.createdAt,
    this.error,
    this.displayId,
    this.menuPortrait,
    this.compact = false,
    this.avatar,
    this.onRetry,
    this.onCheck,
    this.onRestore,
    this.composerOccupied = false,
    this.source = InteractionSource.programmatic,
    super.key,
  }) : _message = null,
       senderRef = null,
       continued = false,
       newDay = false,
       statusLine = true;
  final CommunityLocalMessage? _message;
  final String text, state;
  final String? error, displayId;
  final Widget? menuPortrait;
  final bool compact;
  final DateTime? createdAt;
  final String? avatar, senderRef;
  final VoidCallback? onRetry, onCheck, onRestore;
  final bool composerOccupied;

  /// Organization surfaces only: continues your previous message's group /
  /// starts a new day, as its server copy will.
  final bool continued, newDay;

  /// Organization surfaces only: false on an earlier copy while a newer one
  /// of yours is going through (only the newest shows "发送中…" / "已发送").
  final bool statusLine;

  /// Presentation provenance only. Unreported/menu work stays static rather
  /// than being labelled as a pointer command.
  final InteractionSource source;

  @override
  Widget build(BuildContext context) {
    final message = _message;
    final state = message?.state ?? this.state;
    final text = message?.intent.text ?? this.text;
    final error = message?.error ?? this.error;
    String t(String key) => communityChatText(context, key);
    final failed = state == 'failed', unknown = state == 'unknown';
    final below =
        message != null && !failed && !unknown && OrganizationHolo.of(context);
    final created = message?.createdAt ?? createdAt!;
    final id =
        message?.intent.requestId ??
        displayId ??
        created.microsecondsSinceEpoch.toString();
    final small = Theme.of(context).textTheme.bodySmall;
    final bubble = OutgoingMessageBubble(
      id: id,
      state: switch (state) {
        'sending' => DirectOutgoingState.sending,
        'sent' => DirectOutgoingState.confirmed,
        _ => DirectOutgoingState.failed,
      },
      senderRef: message == null
          ? null
          : ChatBubbleSkinSourceScope.selfOf(context) ?? senderRef,
      avatar: avatar,
      avatarWidget: menuPortrait,
      compact: compact,
      menuLayout: message == null,
      sentAt: created,
      motionId: message == null ? null : ('community-local', id),
      continued: below && continued,
      time: communicationTime(created, AppStrings.of(context).locale),
      onRetry: failed ? onRetry : null,
      failureMessage: unknown ? t('localUnknown') : null,
      failureActions: [
        if (unknown)
          OutgoingMessageLink(
            t('checkSend'),
            onCheck,
            ValueKey('chat-send-check-$id'),
          ),
        if (failed) ...[
          OutgoingMessageLink(
            AppStrings.of(context).text('direct.send.retry'),
            onRetry,
            ValueKey('chat-send-retry-$id'),
          ),
          OutgoingMessageLink(
            t('restoreLocalDraft'),
            onRestore,
            ValueKey('chat-send-restore-$id'),
          ),
          if (composerOccupied) Text(t('restoreLocalBlocked'), style: small),
        ],
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (text.isNotEmpty)
            SelectableText(text, contextMenuBuilder: starBridgeTextContextMenu),
          if (message?.intent.attachment case final attachment?)
            Text('${t('preset')} · ${attachment['title'] ?? ''}'),
          if (failed && error == 'rateLimited')
            Text(
              t('localRateLimited'),
              style: small?.copyWith(color: context.tokens.colors.danger),
            ),
          if (!below && state == 'sent') Text(t('localSent'), style: small),
        ],
      ),
    );
    if (!below) return bubble;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (newDay) CommunityChatDayBreak(message.createdAt),
        bubble,
        if (statusLine) CommunityChatSendNote(sent: state == 'sent'),
      ],
    );
  }
}
