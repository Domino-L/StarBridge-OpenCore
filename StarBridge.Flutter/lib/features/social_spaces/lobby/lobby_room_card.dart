import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/surfaces/starbridge_surface.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../common/user_avatar_menu.dart';
import '../../party_rooms/room_display.dart' show RoomFact, RoomTagChips;
import '../social_space_controls.dart';
import 'bridge_room_lobby.dart';
import 'space_avatar.dart';

String lobbyText(BuildContext context, String key) =>
    spaceText(context, 'lobby.$key');

/// D434: one lobby room, laid out like the old lobby card (title, host,
/// count, join decision, facts and tags). No member preview, presence or
/// expiry: the lobby lists none of them, and a room may never expire.
class LobbyRoomCard extends StatelessWidget {
  const LobbyRoomCard({
    required this.room,
    required this.joined,
    required this.joining,
    required this.onJoin,
    required this.onOpen,
    super.key,
  });

  final LobbyRoom room;
  final bool joined, joining;
  final VoidCallback? onJoin, onOpen;

  @override
  Widget build(BuildContext context) {
    String t(String key) => lobbyText(context, key);
    final colors = context.tokens.colors;
    final text = Theme.of(context).textTheme;
    final full = room.memberCount >= room.capacity;
    final closes = room.recruitmentClosesAt?.toLocal();
    final dates = MaterialLocalizations.of(context);
    final host = room.ownerName.trim();
    final ownerRef = room.ownerRef;
    final hostPrefix = '${t('host')} · ';
    final hostStyle = text.bodySmall?.copyWith(color: colors.textSecondary);
    Widget hostText(String value) => Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: hostStyle,
    );
    final Widget decision = joined
        ? StarBridgeActionButton(
            controlKey: ValueKey('lobby-open-${room.key}'),
            onActivate: onOpen == null ? null : (_) => onOpen!(),
            child: Text(t('joined')),
          )
        : full
        ? Text(t('full'), style: TextStyle(color: colors.warning))
        : StarBridgeActionButton(
            controlKey: ValueKey('lobby-join-${room.key}'),
            kind: StarBridgeActionKind.primary,
            onActivate: joining || onJoin == null ? null : (_) => onJoin!(),
            child: Text(t(room.approval ? 'apply' : 'join')),
          );
    return StarBridgeSurface(
      key: ValueKey('lobby-room-${room.key}'),
      role: SurfaceRole.panel,
      padding: EdgeInsets.zero,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: joined
                  ? colors.stateAccent
                  : colors.textSecondary.withValues(alpha: .2),
              width: 3,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SpaceAvatar(name: host, link: room.ownerAvatar, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(room.name, style: text.titleMedium),
                      if (ownerRef == null || host.isEmpty)
                        hostText(
                          '$hostPrefix${host.isEmpty ? t('hostHidden') : host}',
                        )
                      else
                        Row(
                          children: [
                            hostText(hostPrefix),
                            Flexible(
                              child: UserAvatarMenu(
                                name: host,
                                target: UserTarget('market', ownerRef),
                                includeSocialActions: false,
                                child: hostText(host),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Semantics(
                  label: t('members'),
                  child: Text(
                    '${room.memberCount} / ${room.capacity}',
                    style: text.titleMedium?.copyWith(
                      fontFamily: context.tokens.typography.monoFamily,
                      color: full ? colors.warning : colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                decision,
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 30,
              runSpacing: 10,
              children: [
                RoomFact(
                  t('language'),
                  lobbyChoice(context, 'language', room.language),
                  emphasis: true,
                ),
                RoomFact(
                  t('admission'),
                  lobbyChoice(context, 'admission', room.admission),
                ),
                RoomFact(t('voice'), lobbyChoice(context, 'voice', room.voice)),
                RoomFact(
                  t('eligibility'),
                  lobbyChoice(context, 'eligibility', room.eligibility),
                ),
                if (closes != null)
                  RoomFact(
                    t('recruitment'),
                    '${dates.formatShortDate(closes)} '
                    '${dates.formatTimeOfDay(TimeOfDay.fromDateTime(closes))}',
                  ),
              ],
            ),
            if (room.tags case final tags when tags.isNotEmpty) ...[
              const SizedBox(height: 12),
              RoomTagChips(tags: tags),
            ],
          ],
        ),
      ),
    );
  }
}

/// A lobby value's label; an unknown value reads as itself.
String lobbyChoice(BuildContext context, String group, String value) {
  final key = 'lobby.$group.$value';
  final label = spaceText(context, key);
  return label == 'spaces.$key' ? value : label;
}
