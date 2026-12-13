import '../../app/routing/chat_window_entry.dart';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../app/shell/chrome/presence_color.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../party_rooms/party_rooms_module.dart';
import '../party_rooms/room_invitation_dialog.dart';
import '../party_rooms/room_member_policy.dart';
import 'home_live_data.dart';
import 'home_shelf_data.dart';

/// 好友和房间 (H4): friends in the game first (blue), recruiting rooms in
/// between, then the other friends on line. While you are in a room the room
/// list only has yours, so the row lists friends and says "你在房间里".
/// Null leaves it out: local mode, or friends never read.
HomeShelfData? homeSocialShelf(
  BuildContext context, {
  required HomeLiveData data,
  required PartyRoomsModule rooms,
  required bool compact,
}) {
  final friends = data.friends?.rows;
  if (friends == null || data.accountKind() == HomeAccountKind.local) {
    return null;
  }
  final strings = AppStrings.of(context);
  void open(String route) =>
      Actions.maybeInvoke(context, OpenDestinationIntent(route));
  String count(String key, int n) =>
      strings.text(key).replaceFirst('{n}', '$n');
  final current = rooms.currentRoom;
  // The rooms page's own rule (host of the current room, invitations and
  // management supported, commands allowed); user D145 甲.
  final invite = current != null && rooms.canInvite;
  final directory = rooms.directory;
  final recruiting = current != null || directory == null
      ? const <PartyRoom>[]
      : [
          for (final room in directory.rooms)
            if (room.isPublic &&
                room.members.length < room.capacity &&
                !roomRecruitmentClosed(room, directory.serverTime))
              room,
        ];
  HomeShelfCard friendCard(HomeFriend friend) => HomeShelfCard(
    id: 'friend-${friend.id}',
    width: 200,
    important: friend.presence == HomeFriendPresence.inGame,
    onOpen:
        friend.message == null ||
            ChatWindowScope.disabledReason(context) != null
        ? null
        : () => friend.message!(context),
    builder: (_) => HomeFriendCard(
      friend: friend,
      compact: compact,
      invite: invite
          ? () => showRoomInvitations(context, rooms, host: true)
          : null,
    ),
  );
  final playing = friends
      .where((friend) => friend.presence == HomeFriendPresence.inGame)
      .toList();
  final others = friends
      .where((friend) => friend.presence != HomeFriendPresence.inGame)
      .toList();
  return HomeShelfData(
    id: HomeShelfId.social,
    cardWidth: 200,
    // The order here is the rule; important friends are already first.
    prioritize: false,
    countTotal: false,
    headline: playing.isEmpty
        ? null
        : count('home.social.playing', playing.length),
    countDetail: [
      if (friends.isNotEmpty) count('home.social.onlineCount', friends.length),
      if (current != null) strings.text('home.social.inRoom'),
      if (recruiting.isNotEmpty)
        count('home.social.roomsCount', recruiting.length),
    ].join(' · '),
    emptyText: strings.text('home.social.empty'),
    onOpenAll: () => open('/friends'),
    cards: [
      for (final friend in playing) friendCard(friend),
      for (final room in recruiting)
        HomeShelfCard(
          id: 'room-${room.id}',
          width: 300,
          onOpen: () {
            rooms.select(room.id);
            open('/rooms');
          },
          builder: (_) => HomeRecruitingRoomCard(room: room, compact: compact),
        ),
      for (final friend in others) friendCard(friend),
    ],
  );
}

class HomeFriendCard extends StatelessWidget {
  const HomeFriendCard({
    required this.friend,
    required this.compact,
    this.invite,
    super.key,
  });

  final HomeFriend friend;
  final bool compact;

  /// Set while you host a room and may invite: the button invites instead
  /// of opening the conversation.
  final VoidCallback? invite;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final (label, presenceKey) = switch (friend.presence) {
      HomeFriendPresence.inGame => ('home.social.inGame', 'presence.inGame'),
      HomeFriendPresence.online => ('home.social.online', 'presence.online'),
      HomeFriendPresence.away => ('home.social.away', 'presence.away'),
    };
    final dot = presenceColor(colors, presenceKey);
    final message = friend.message;
    final action = invite ?? (message == null ? null : () => message(context));
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          friend.avatar(context, compact ? 44 : 52),
          SizedBox(height: compact ? 10 : 14),
          Text(
            friend.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 14 : 16,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                child: const SizedBox.square(dimension: 7),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  strings.text(label),
                  key: Key('home-friend-presence-${friend.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12 : 13,
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          if (action != null)
            OutlinedButton(
              key: Key('home-friend-action-${friend.id}'),
              onPressed:
                  invite == null &&
                      ChatWindowScope.disabledReason(context) != null
                  ? null
                  : action,
              child: Text(
                (invite == null
                        ? ChatWindowScope.disabledReason(context)
                        : null) ??
                    strings.text(
                      invite != null
                          ? 'home.social.invite'
                          : 'home.social.message',
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

class HomeRecruitingRoomCard extends StatelessWidget {
  const HomeRecruitingRoomCard({
    required this.room,
    required this.compact,
    super.key,
  });

  final PartyRoom room;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final small = TextStyle(
      fontSize: compact ? 12 : 13,
      color: colors.textSecondary,
    );
    final host = room.members.where((member) => member.isHost).firstOrNull;
    final tag = room.tags.firstOrNull?.text;
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: strings.text('home.social.recruiting'),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: colors.success,
                  ),
                ),
                if (tag != null && tag.isNotEmpty) TextSpan(text: '  $tag'),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
          SizedBox(height: compact ? 10 : 14),
          Text(
            room.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 14 : 16,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          if (host != null)
            Text(
              strings
                  .text('home.social.host')
                  .replaceFirst(
                    '{name}',
                    host.callsign.isEmpty ? host.gameId : host.callsign,
                  ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small,
            ),
          SizedBox(height: compact ? 8 : 12),
          Text(
            strings
                .text('home.social.members')
                .replaceFirst('{members}', '${room.members.length}')
                .replaceFirst('{capacity}', '${room.capacity}'),
            style: TextStyle(
              fontSize: compact ? 20 : 24,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const Spacer(),
          Text(
            '${strings.text('home.social.look')} ›',
            style: small.copyWith(color: colors.info),
          ),
        ],
      ),
    );
  }
}
