import '../../app/routing/chat_window_entry.dart';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../app/shell/chrome/presence_color.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../party_rooms/party_rooms_module.dart';
import '../party_rooms/room_invitation_dialog.dart';
import 'home_friend_name_card.dart';
import 'home_live_data.dart';
import 'home_shelf_data.dart';

/// 社交 (user 12-12): today's sign first (the daily sign feature's own
/// card), then friends in the game (blue), then the other friends on line.
/// Rooms stay on the rooms page. Null leaves it out: local mode, or neither
/// friends nor the sign to show.
HomeShelfData? homeSocialShelf(
  BuildContext context, {
  required HomeLiveData data,
  required PartyRoomsModule rooms,
  required bool compact,
  HomeDailySign? dailySign,
}) {
  if (data.accountKind() == HomeAccountKind.local) return null;
  final friends = data.friends?.rows;
  final sign = dailySign?.card;
  if (friends == null && sign == null) return null;
  final strings = AppStrings.of(context);
  void open(String route) =>
      Actions.maybeInvoke(context, OpenDestinationIntent(route));
  String count(String key, int n) =>
      strings.text(key).replaceFirst('{n}', '$n');
  // The rooms page's own rule (host of the current room, invitations and
  // management supported, commands allowed); user D145 甲.
  final invite = rooms.currentRoom != null && rooms.canInvite;
  // Beside the sign the row keeps the sign's own height (D926), so friends
  // narrow to 168 and stand as name cards (D936).
  final tall = sign != null;
  HomeShelfCard friendCard(HomeFriend friend) => HomeShelfCard(
    id: 'friend-${friend.id}',
    width: tall ? 168 : null,
    important: friend.presence == HomeFriendPresence.inGame,
    // A name card is its own Tab stop with a focus ring (D945).
    onOpen:
        tall ||
            friend.message == null ||
            ChatWindowScope.disabledReason(context) != null
        ? null
        : () => friend.message!(context),
    builder: (_) => HomeFriendCard(
      friend: friend,
      compact: compact,
      tall: tall,
      invite: invite
          ? () => showRoomInvitations(context, rooms, host: true)
          : null,
    ),
  );
  final rows = friends ?? const <HomeFriend>[];
  final playing = rows
      .where((friend) => friend.presence == HomeFriendPresence.inGame)
      .toList();
  final others = rows
      .where((friend) => friend.presence != HomeFriendPresence.inGame)
      .toList();
  return HomeShelfData(
    id: HomeShelfId.social,
    cardWidth: 200,
    // The sign keeps its size from 动态 before 12-12 (D926, D933): 420 wide,
    // 252 high, 300 until today's draw.
    cardHeight: sign != null
        ? (dailySign!.drawn ? 252 : 300)
        : playing.any((friend) => friend.details != null)
        ? 200
        : 140,
    // The order here is the rule; important friends are already first.
    prioritize: false,
    countTotal: false,
    headline: playing.isEmpty
        ? null
        : count('home.social.playing', playing.length),
    countDetail: rows.isEmpty
        ? null
        : count('home.social.onlineCount', rows.length),
    emptyText: strings.text('home.social.empty'),
    onOpenAll: () => open('/friends'),
    cards: [
      if (sign != null)
        HomeShelfCard(
          id: sign.id,
          builder: sign.builder,
          important: sign.important,
          width: 420,
          onOpen: sign.onOpen,
        ),
      for (final friend in playing) friendCard(friend),
      for (final friend in others) friendCard(friend),
    ],
  );
}

class HomeFriendCard extends StatelessWidget {
  const HomeFriendCard({
    required this.friend,
    this.compact = false,
    this.tall = false,
    this.invite,
    super.key,
  });

  final HomeFriend friend;
  final bool compact;

  /// Beside the sign: the friend shows as a name card.
  final bool tall;

  /// Set while you host a room and may invite: the button invites instead
  /// of opening the conversation.
  final VoidCallback? invite;

  @override
  Widget build(BuildContext context) {
    if (tall) {
      return HomeFriendNameCard(
        friend: friend,
        compact: compact,
        invite: invite,
      );
    }
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final (label, presenceKey) = switch (friend.presence) {
      HomeFriendPresence.inGame => ('home.social.inGame', 'presence.inGame'),
      HomeFriendPresence.online => ('home.social.online', 'presence.online'),
      HomeFriendPresence.away => ('home.social.away', 'presence.away'),
    };
    final dot = presenceColor(colors, presenceKey);
    final details = friend.presence == HomeFriendPresence.inGame
        ? friend.details?.call(context)
        : null;
    final message = friend.message;
    final action = invite ?? (message == null ? null : () => message(context));
    final chatOff = ChatWindowScope.disabledReason(context);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Two name lines on every card: a long name shows whole, and the
          // buttons stay on one line across the row.
          SizedBox(
            height: 58,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                friend.avatar(context, 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        friend.name,
                        key: Key('home-friend-name-${friend.id}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: dot,
                              shape: BoxShape.circle,
                            ),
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
                                fontSize: 12,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (details != null) ...[
            const SizedBox(height: 6),
            if (details.server case final server?)
              Text(
                server,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: details.sameServer
                      ? colors.info
                      : colors.textSecondary,
                  fontWeight: details.sameServer
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            if (details.ship case final ship?)
              _detail(context, strings.text('home.friend.ship'), ship),
            if (details.location case final location?)
              _detail(context, strings.text('home.friend.location'), location),
          ],
          const Spacer(),
          if (action != null)
            OutlinedButton(
              key: Key('home-friend-action-${friend.id}'),
              style: OutlinedButton.styleFrom(
                // Compact shelves scale the 200-high card down to 170.
                minimumSize: compact && details != null
                    ? Size(0, context.tokens.density.compactControlHeight)
                    : null,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: invite == null && chatOff != null ? null : action,
              child: Text(
                (invite == null ? chatOff : null) ??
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

  Text _detail(BuildContext context, String label, String value) {
    final colors = context.tokens.colors;
    return Text.rich(
      TextSpan(
        text: '$label  ',
        children: [
          TextSpan(
            text: value,
            style: TextStyle(color: colors.textPrimary),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, height: 1.3, color: colors.textSecondary),
    );
  }
}
