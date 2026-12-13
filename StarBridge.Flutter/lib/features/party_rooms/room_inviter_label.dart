import 'package:flutter/material.dart';

import '../common/user_avatar_menu.dart';
import 'room_invitations.dart';

class RoomInviterLabel extends StatelessWidget {
  const RoomInviterLabel({
    required this.prefix,
    required this.invitation,
    super.key,
  });

  final String prefix;
  final RoomInvitation invitation;

  @override
  Widget build(BuildContext context) {
    final name = invitation.inviter;
    final reference = invitation.inviterRef;
    if (reference == null || name.isEmpty) return Text('$prefix$name');

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: prefix),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: UserAvatarMenu(
              name: name,
              target: UserTarget(
                'room',
                reference,
                query: invitation.inviterGameId,
              ),
              child: Text(
                name,
                textScaler: TextScaler.noScaling,
                style: DefaultTextStyle.of(context).style
                    .copyWith(inherit: false),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
