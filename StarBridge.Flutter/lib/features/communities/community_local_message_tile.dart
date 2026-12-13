import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../app/localization/app_strings.dart';
import '../common/chat_bubble_skin_source.dart';
import '../direct_messages/chat_message_bubble.dart';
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
       createdAt = null;

  /// A menu receives display data only, never synthetic domain request IDs.
  const CommunityLocalMessageTile.presentation({
    required this.text,
    required this.state,
    required this.createdAt,
    this.error,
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
  final String? error;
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
    final status = switch (state) {
      'sending' => 'localSending',
      'sent' => 'localSent',
      'unknown' => 'localUnknown',
      _ => error == 'rateLimited' ? 'localRateLimited' : 'localFailed',
    };
    final warning = state == 'failed' || state == 'unknown';
    // D543 (方向 A): on organization surfaces "发送中…" / "已发送" sit under
    // the bubble, so the bubble keeps its height when the server copy lands.
    final below = message != null && !warning && OrganizationHolo.of(context);
    final statusColor = warning
        ? context.tokens.colors.warning
        : Theme.of(context).textTheme.bodySmall?.color;
    final bubble = ChatBubbleSkinBinding(
      senderRef: message == null
          ? null
          : ChatBubbleSkinSourceScope.selfOf(context) ?? senderRef,
      builder: (context, skin) => ChatMessageBubble(
        legacyLayout: message == null,
        skin: skin,
        sentAt: message?.createdAt,
        unconfirmed: message != null,
        motionId: message == null
            ? null
            : ('community-local', message.intent.requestId),
        incoming: false,
        continued: below && continued,
        sender: t('self'),
        avatar: avatar,
        time: communicationTime(
          message?.createdAt ?? createdAt!,
          AppStrings.of(context).locale,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (text.isNotEmpty)
              SelectableText(
                text,
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            if (message?.intent.attachment case final attachment?)
              Text('${t('preset')} · ${attachment['title'] ?? ''}'),
            if (!below) ...[
              const SizedBox(height: 6),
              Semantics(
                liveRegion: warning,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: state == 'sending'
                          ? StarBridgeInteractionRegion(
                              child: Builder(
                                builder: (context) {
                                  final data = InteractionScope.of(context);
                                  final animate =
                                      data.animates &&
                                      source == InteractionSource.pointer;
                                  return InteractionScope(
                                    data: data.copyWith(reduceMotion: !animate),
                                    child: SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: SuiteBusyFrame(
                                        busy: true,
                                        radius: 0,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          value: animate ? null : .5,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            )
                          : StandardIcon(
                              warning
                                  ? StandardIconSemantic.warningAmber
                                  : StandardIconSemantic.checkCircle,
                              size: 14,
                              color: statusColor,
                            ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        t(status),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: statusColor),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (warning) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  StarBridgeActionButton(
                    onActivate: (state == 'failed' ? onRetry : onCheck) == null
                        ? null
                        : (_) => (state == 'failed' ? onRetry : onCheck)!(),
                    tone: ActionTone.warning,
                    minHeight: 44,
                    nativeStyle: OutlinedButton.styleFrom(
                      foregroundColor: context.tokens.colors.warning,
                      side: BorderSide(color: context.tokens.colors.warning),
                      minimumSize: const Size(64, 44),
                    ),
                    child: Text(t(state == 'failed' ? 'retry' : 'checkSend')),
                  ),
                  if (state == 'failed')
                    StarBridgeActionButton(
                      onActivate: onRestore == null
                          ? null
                          : (_) => onRestore!(),
                      kind: StarBridgeActionKind.quiet,
                      minHeight: 44,
                      nativeStyle: TextButton.styleFrom(
                        minimumSize: const Size(64, 44),
                      ),
                      child: Text(t('restoreLocalDraft')),
                    ),
                ],
              ),
              if (state == 'failed' && composerOccupied)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    t('restoreLocalBlocked'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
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
