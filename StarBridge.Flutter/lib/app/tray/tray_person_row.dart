import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/embedded_avatar.dart';
import '../shell/chrome/presence_color.dart';
import '../presence/manual_presence_widgets.dart';

/// Display-only facts about the signed-in person. The avatar is the same
/// bounded inline image the account menu shows (never a path or a URL), and
/// the location is only filled when the main window allows showing it.
@immutable
class TrayPerson {
  const TrayPerson({
    required this.name,
    required this.presenceKey,
    this.avatar,
    this.location,
  });
  final String name;

  /// Confirmed own status only; null or an unconfirmed key shows no status
  /// (never "连接待确认", 10-22 rule).
  final String? presenceKey;
  final String? avatar;
  final String? location;
}

/// 0.7.4 TODO 24 (tray B): user 11-20 "所有头像都要不是圆的" — the avatar is
/// the account menu's rounded square (`shape.small`) with a 1 px presence
/// ring, and the initial letter when there is no photo.
class TrayPersonRow extends StatelessWidget {
  const TrayPersonRow({required this.person, super.key});
  final TrayPerson person;

  /// Own statuses the account menu shows; anything else is left out.
  static const _shown = {
    'presence.online',
    'presence.inGame',
    'presence.away',
    'presence.invisible',
    'presence.manualOffline',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final key = switch (person.presenceKey) {
      final value? when _shown.contains(value) => value,
      _ => null,
    };
    final ring = key == null
        ? tokens.surfaces.raised.border
        : key == 'presence.invisible'
        ? tokens.colors.offline
        : presenceColor(tokens.colors, key);
    final status = key == null ? null : manualPresenceText(context, key);
    final initial = person.name.trim().isEmpty
        ? '?'
        : person.name.trim().characters.first.toUpperCase();
    return Row(
      key: const Key('tray-person'),
      children: [
        Container(
          key: const Key('tray-person-avatar'),
          width: 40,
          height: 40,
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tokens.surfaces.raised.fill,
            borderRadius: tokens.shape.small,
            border: Border.all(color: ring, width: tokens.stroke.hairline),
          ),
          child: EmbeddedAvatar(
            source: person.avatar,
            fallback: Text(
              initial,
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.colors.textPrimary,
              ),
            ),
          ),
        ),
        SizedBox(width: tokens.space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                person.name,
                key: const Key('tray-person-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              if (status != null)
                Text.rich(
                  key: const Key('tray-person-status'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: status,
                        style: TextStyle(color: ring),
                      ),
                      if (person.location case final location?
                          when key == 'presence.inGame')
                        TextSpan(text: ' · $location'),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.colors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
