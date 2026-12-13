import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/chat_message_grouping.dart';
import '../common/user_interaction.dart';
import 'chat_message_bubble.dart';
import 'direct_message_outgoing_bubble.dart';
import 'direct_message_identity_notice.dart';
import 'direct_messages_module.dart';

/// Oldest first: confirmed history with the user's failed messages placed at
/// the time they were written (2026-11-19: a failed bubble must not drop below
/// later messages that did go out). Messages still sending, or confirmed but
/// not yet in history, are returned separately and stay at the bottom.
({List<Object> timeline, List<DirectOutgoing> pinned}) directMessageTimeline(
  List<DirectMessage> history,
  List<DirectOutgoing> outgoing,
) {
  final pinned = [
    for (final entry in outgoing)
      if (entry.state != DirectOutgoingState.failed) entry,
  ];
  final failed = [
    for (final entry in outgoing)
      if (entry.state == DirectOutgoingState.failed) entry,
  ];
  // Stable: equal times keep history first and failed entries in queue order.
  final order = List<int>.generate(failed.length, (i) => i)
    ..sort((a, b) {
      final byTime = failed[a].time.compareTo(failed[b].time);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  final timeline = <Object>[];
  var next = 0;
  for (final message in history) {
    while (next < order.length &&
        failed[order[next]].time.isBefore(message.time)) {
      timeline.add(failed[order[next++]]);
    }
    timeline.add(message);
  }
  while (next < order.length) {
    timeline.add(failed[order[next++]]);
  }
  return (timeline: timeline, pinned: pinned);
}

/// Newest first: the user's messages still sending (A2), then history with
/// failed messages at their own time, then the "older" control.
class DirectMessageHistoryList extends StatelessWidget {
  const DirectMessageHistoryList({
    required this.module,
    required this.target,
    required this.scroll,
    required this.messageKeys,
    required this.time,
    required this.body,
    this.openProfile,
    super.key,
  });
  final DirectMessagesModule module;
  final Conversation target;
  final ScrollController scroll;
  final Map<String, GlobalKey> messageKeys;
  final String Function(DateTime) time;
  final Widget Function(DirectMessage) body;
  final VoidCallback? openProfile;

  @override
  Widget build(BuildContext context) {
    String t(String key) => AppStrings.of(context).text('direct.$key');
    final outgoing = module.outgoing;
    final history = module.messages;
    final (:timeline, :pinned) = directMessageTimeline(history, outgoing);
    if (history.isEmpty && outgoing.isEmpty && !module.hasOlder) {
      return Center(
        child: Text(
          t(
            module.busy
                ? 'loading'
                : module.error == 'identity_unavailable'
                ? directIdentitySyncHint(context, module)
                : module.error == 'not_migrated'
                ? 'error.not_migrated'
                : module.error != null || module.historySyncError != null
                ? 'refreshHint'
                : 'emptyHistory',
          ),
        ),
      );
    }
    final userTarget = UserTarget(
      'conversation',
      target.ref,
      query: target.gameId,
    );
    Widget readOnly(Widget child) =>
        module.authorizationExpired ? IgnorePointer(child: child) : child;
    final selfRef = ChatBubbleSkinSourceScope.selfOf(context);
    final entries = [...timeline, ...pinned];
    final firstUnread = history.reversed
        .where((message) => message.incoming)
        .take(target.unread)
        .lastOrNull;
    ChatMessageGroupEntry? groupEntry(Object item) => switch (item) {
      DirectMessage(:final incoming, :final time, kind: 'player') => (
        senderRef: incoming ? target.ref : selfRef,
        isSelf: !incoming,
        time: time,
      ),
      DirectOutgoing(:final time) => (
        senderRef: selfRef,
        isSelf: true,
        time: time,
      ),
      _ => null,
    };

    final list = ListView.builder(
      key: ValueKey(target.ref),
      controller: scroll,
      reverse: true,
      itemCount: entries.length + 1,
      itemBuilder: (context, index) {
        if (index == entries.length) {
          return Center(
            child: module.hasOlder
                ? StarBridgeActionButton(
                    controlKey: const ValueKey('chat-older'),
                    kind: StarBridgeActionKind.quiet,
                    onActivate: module.busy || module.authorizationExpired
                        ? null
                        : (_) => module.load(older: true),
                    child: Text(t('older')),
                  )
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(t('start')),
                  ),
          );
        }
        final position = entries.length - 1 - index;
        final item = entries[position];
        final current = groupEntry(item);
        final previous = position == 0
            ? null
            : groupEntry(entries[position - 1]);
        final continued =
            current != null &&
            chatMessageContinues(
              previous,
              current,
              breakBefore:
                  identical(item, firstUnread) ||
                  chatMessageNewDay(previous?.time, current.time),
            );
        if (item is DirectOutgoing) {
          return readOnly(
            DirectOutgoingBubble(
              key: ValueKey('outgoing-${item.id}'),
              message: item,
              senderRef: selfRef,
              motionId: ('direct', target.ref, item.id),
              time: time(item.time),
              avatar: module.viewerAvatar,
              userTarget: userTarget,
              continued: continued,
              onRetry: module.identityRefused
                  ? null
                  : () => module.retrySend(item.id),
            ),
          );
        }
        final message = item as DirectMessage;
        return KeyedSubtree(
          key: messageKeys.putIfAbsent(message.id, GlobalKey.new),
          child: readOnly(
            ChatBubbleSkinBinding(
              senderRef: message.incoming ? target.ref : selfRef,
              builder: (context, skin) => ChatMessageBubble(
                skin: skin,
                motionId: ('direct', target.ref, message.id),
                sentAt: message.time,
                privateConversation: true,
                continued: continued,
                onViewProfile: message.incoming ? openProfile : null,
                userTarget: userTarget,
                key: ValueKey(message.id),
                incoming: message.incoming,
                sender: message.incoming ? target.name : t('me'),
                time: time(message.time),
                avatar: message.incoming ? target.avatar : module.viewerAvatar,
                allowProfileUrl: !message.incoming,
                child: body(message),
              ),
            ),
          ),
        );
      },
    );
    return Opacity(
      key: const ValueKey('direct-history-opacity'),
      opacity: module.authorizationExpired ? 0.55 : 1,
      child: list,
    );
  }
}
