import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../communities/community_announcement_details.dart';
import '../communities/community_announcements_copy.dart';
import '../communities/community_announcements_dialog.dart';
import 'organization_activity_page.dart';

typedef ActivityContentBuilder = Widget Function(
  ActivityAnnouncement? announcement,
  VoidCallback? history,
  Widget? createAction,
  Widget? readFeedback,
);

Widget activityAnnouncements(
  CommunityAnnouncementEntry entry,
  ActivityContentBuilder content,
) => CommunityAnnouncementEntry(
  key: entry.key,
  port: entry.port,
  targetRef: entry.targetRef,
  controller: entry.controller,
  activityBuilder: (context, model, history, open, create) {
    final action = create == null
        ? null
        : StarBridgeActionButton(
            controlKey: const Key('community-announcement-create-entry'),
            kind: StarBridgeActionKind.primary,
            onActivate: (_) => create(),
            child: Text(communityAnnouncementText(context, 'create')),
          );
    final row = model.page?.current;
    if (model.error != null || model.showProgress) {
      return content(
        null,
        history,
        action,
        CommunityAnnouncementReadFeedback(model: model),
      );
    }
    if (row == null) return content(null, history, action, null);
    return CommunityAnnouncementDetails(
      key: const Key('community-announcement-expanded'),
      model: model,
      entry: row,
      summaryBuilder: (context, entry) {
        final author = entry.author;
        final name = author.callsign.isNotEmpty
            ? author.callsign
            : author.gameId;
        final date = MaterialLocalizations.of(context)
            .formatShortDate(entry.publishedAt.toLocal());
        return content(
          (
            title: entry.title,
            body: entry.content,
            attribution: [if (name.isNotEmpty) name, date].join(' · '),
            open: open,
          ),
          history,
          action,
          null,
        );
      },
    );
  },
);
