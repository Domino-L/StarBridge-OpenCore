import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/social_read_activity.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'notification_inbox_controller.dart';

/// The status lines above the inbox list: read activity, refresh/write
/// failures and the partial-SCM note.
List<Widget> inboxNotes(
  BuildContext context,
  NotificationInboxController c,
  Object owner,
  SocialReadActivityBinding activity,
  String Function(String cn, String tw, String en) t,
  AppStrings strings,
) {
  Widget note(String text, {bool warning = false}) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        color: warning
            ? context.tokens.colors.warning
            : context.tokens.colors.textSecondary,
      ),
    ),
  );
  return [
    if (c.busy)
      SocialReadActivity(
        key: ValueKey((owner, activity.revision)),
        height: 4,
        source: activity.source,
        opening: activity.opening,
        label: t('正在更新通知…', '正在更新通知…', 'Updating notifications…'),
      ),
    if (c.error == 'write' ||
        (c.error != null && c.error != 'signedOut' && c.items.isNotEmpty))
      note(
        c.error == 'write'
            ? strings.text('notification.inbox.markReadFailed')
            : t(
                '暂时无法刷新，下面是上次读到的通知。',
                '暫時無法重新整理，下面是上次讀到的通知。',
                'Could not refresh; showing the last notifications read.',
              ),
        warning: c.error != 'write',
      ),
    if (c.scmPartial) note(strings.text('notification.inbox.partial')),
  ];
}
