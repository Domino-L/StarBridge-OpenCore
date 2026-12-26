import '../common/last_online_days.dart';
import '../../shared/guide/guide_empty_state.dart';
import '../../app/routing/open_destination_intent.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../app/localization/app_strings.dart';
import '../../app/shell/widgets/attention_badge.dart';
import '../../app/shell/chrome/presence_color.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../common/user_avatar_menu.dart';
import '../common/social_identity_text.dart';
import 'chat_window_list_style.dart';
import 'direct_message_conversation_tag.dart';
import 'direct_message_identity_notice.dart';
import 'direct_messages_module.dart';
import 'direct_message_row_menu.dart';
import 'chat_avatar.dart';
import 'communication_time_formatter.dart';

/// Directory projection only; selection, drafts and commands stay with the page.
class DirectMessageDirectory extends StatelessWidget {
  const DirectMessageDirectory({
    required this.module,
    required this.search,
    required this.onOpen,
    this.onOpenProfile,
    this.include,
    this.extra = const [],
    super.key,
  });
  final DirectMessagesModule module;
  final String search;

  /// C7: the messages page's friends/trade filter (null: every row).
  final bool Function(Conversation)? include;

  /// C7: group rows, merged into the list by their last activity.
  final List<DirectoryExtraRow> extra;
  final Future<void> Function(Conversation) onOpen;
  final void Function(Conversation)? onOpenProfile;

  List<Conversation> _matches() => [
    for (final row in module.visible)
      if ((include?.call(row) ?? true) &&
          (search.isEmpty ||
              row.name.toLowerCase().contains(search) ||
              row.gameId.toLowerCase().contains(search)))
        row,
  ];

  List<DirectoryExtraRow> _matchingExtras() => [
    for (final row in extra)
      if (search.isEmpty || row.name.toLowerCase().contains(search)) row,
  ];

  /// False while this list shows its own empty, loading or failed state.
  bool get hasRows => _matches().isNotEmpty || _matchingExtras().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    String t(String key) => AppStrings.of(context).text('direct.$key');
    String time(DateTime value) =>
        communicationTime(value, AppStrings.of(context).locale);
    final visible = _matches();
    final extras = _matchingExtras();
    // One list, newest first: a group row goes before the first conversation
    // that is older than it.
    final entries = <Object>[...visible];
    for (final row in extras) {
      final at = entries.indexWhere(
        (entry) => entry is Conversation && entry.time.isBefore(row.time),
      );
      entries.insert(at < 0 ? entries.length : at, row);
    }
    if (entries.isEmpty &&
        module.error != 'identity_unavailable' &&
        search.isEmpty &&
        module.loaded &&
        GuideEmptyState.active(context)) {
      return GuideEmptyState(
        'messages',
        onPrimary: () => Actions.maybeInvoke(
          context,
          const OpenDestinationIntent('/friends'),
        ),
      );
    }
    if (entries.isEmpty) {
      if (search.isNotEmpty) {
        return StarBridgePageState.empty(title: t('noSearchResults'));
      }
      if (module.error == 'identity_unavailable') {
        return Center(child: Text(t(directIdentitySyncHint(context, module))));
      }
      if (module.loaded) return StarBridgePageState.empty(title: t('empty'));
      if (module.busy) return StarBridgePageState.loading(title: t('loading'));
      return Center(child: Text(t('refreshHint')));
    }
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        if (entry is DirectoryExtraRow) return entry.build(context);
        final row = entry as Conversation;
        final chatWindow = ChatWindowListStyle.of(context);
        final selected =
            module.selected?.ref == row.ref ||
            (row.conversationKey != null &&
                module.selected?.conversationKey == row.conversationKey);
        return Material(
          color: Colors.transparent,
          child: DirectMessageRowMenu(
            key: ValueKey(('chat-conversation-menu', row.ref)),
            conversation: row,
            onOpen: () => unawaited(onOpen(row)),
            onViewProfile: onOpenProfile == null
                ? null
                : () => onOpenProfile!(row),
            row: (focus) => StarBridgeActionRow(
              controlKey: ValueKey(('chat-conversation', row.ref)),
              focusNode: focus,
              semanticLabel: '${row.name}  ${row.gameId}',
              semanticSelected: selected,
              onActivate: (_, source) => unawaited(
                runStarBridgeActivation<void>(source, () => onOpen(row)),
              ),
              child: ListTile(
                leading: ChatAvatar(
                  onViewProfile: onOpenProfile == null
                      ? null
                      : () => onOpenProfile!(row),
                  label: row.name,
                  listPresenceKey: switch (conversationPresence(
                    row.state,
                    row.presence,
                  )) {
                    final presence? => 'presence.$presence',
                    _ => null,
                  },
                  source: row.avatar,
                  target: UserTarget(
                    'conversation',
                    row.ref,
                    query: row.gameId,
                  ),
                  actions: [
                    AvatarMenuAction(
                      AppStrings.of(context).text('avatar.sendMessage'),
                      () => unawaited(onOpen(row)),
                    ),
                  ],
                ),
                selected: selected,
                selectedTileColor: context.tokens.colors.accent.withValues(
                  alpha: .15,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: SocialIdentityText(
                        callsign: row.name,
                        // The narrow list cut the game ID to "@E…"; the
                        // open conversation's header still shows it (WG1-6).
                        gameId: '',
                        // The chat window bolds only conversations with new
                        // messages (ChatFlash074); the main window, all.
                        callsignStyle: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(
                              fontWeight: !chatWindow || row.unread > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: chatWindow && row.unread > 0
                                  ? context.tokens.colors.textPrimary
                                  : null,
                            ),
                        gameIdColor: context.tokens.colors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        time(row.time),
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 11),
                      ),
                    ),
                  ],
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            row.preview,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                          ),
                        ),
                        const SizedBox(width: 6),
                        chatWindow
                            ? ChatWindowUnreadCount(row.unread)
                            : AttentionCount(count: row.unread),
                      ],
                    ),
                    if (conversationPresence(row.state, row.presence)
                        case final presence?)
                      directMessagePresenceLabel(
                        context,
                        presence,
                        lastOnlineDays: row.lastOnlineDays,
                      )
                    else if (row.state == 'friend' &&
                        row.lastOnlineDays != null)
                      directMessageLastOnlineLabel(
                        context,
                        row.lastOnlineDays!,
                      ),
                    if (directConversationTag(row.state) case final tag?)
                      Text(
                        t(tag),
                        key: ValueKey('direct-conversation-tag-${row.ref}'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A friend whose current presence is unknown (no fresh observation) still
/// shows when they were last online, the same as the friends list.
Widget directMessageLastOnlineLabel(BuildContext context, int days) => Padding(
  padding: const EdgeInsets.only(top: 3),
  child: Text(
    lastOnlineDaysText(days, AppStrings.of(context).locale, prefix: true),
    maxLines: 1,
    overflow: TextOverflow.fade,
    softWrap: false,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: 11,
      color: presenceColor(context.tokens.colors, 'presence.offline'),
    ),
  ),
);

Widget directMessagePresenceLabel(
  BuildContext context,
  String presence, {
  int? lastOnlineDays,
}) => Padding(
  padding: const EdgeInsets.only(top: 3),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: presenceColor(context.tokens.colors, 'presence.$presence'),
        ),
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          offlineWithLastOnline(
            AppStrings.of(context).text('direct.presence.$presence'),
            presence == 'offline' ? lastOnlineDays : null,
            AppStrings.of(context).locale,
          ),
          maxLines: 1,
          overflow: TextOverflow.fade,
          softWrap: false,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 11,
            color: presenceColor(context.tokens.colors, 'presence.$presence'),
          ),
        ),
      ),
    ],
  ),
);

/// C7: a row from another source (a group chat) in the conversation list.
final class DirectoryExtraRow {
  const DirectoryExtraRow({
    required this.key,
    required this.name,
    required this.time,
    required this.build,
  });
  final Object key;
  final String name;
  final DateTime time;
  final WidgetBuilder build;
}
