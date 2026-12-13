import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_announcement_body.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_page.dart' show ActivityAnnouncement;
import 'organization_activity_read_notice.dart';
import 'organization_activity_reader.dart';

/// The retry for a read that failed and may succeed later; a blocked page
/// offers none.
VoidCallback? activityReadRetry(
  OrganizationActivityStatus status,
  OrganizationActivityReader? reader,
) =>
    (status == OrganizationActivityStatus.unavailable ||
            reader?.menuWaiting == true) &&
        reader?.retryAfterSeconds == null &&
        reader?.protocol.block.value == null
    ? () => unawaited(reader?.refresh())
    : null;

/// The default stage: the announcement, or the read status when there is no
/// announcement to show. Returns the widgets directly, so the page tree is the
/// same as when this lived inside the page.
Widget activityStatusStage(
  BuildContext context, {
  required OrganizationActivityStatus status,
  required OrganizationActivityReader? reader,
  required ActivityAnnouncement? announcement,
  required Widget? announcementReadFeedback,
  required VoidCallback? history,
  required Widget? rallyFallback,
  required Widget? rallyStart,
  required Widget? announcementAction,
}) {
  final colors = context.tokens.colors;
  String t(String key) => activityText(context, key);
  (String, String?) statusCopy() => activityStatusCopy(
    status,
    automaticRetry:
        reader?.automaticRetry == true && reader?.retryAfterSeconds == null,
  );
  final detail = statusCopy().$2;
  final ready = status == OrganizationActivityStatus.ready;
  final announcementFeedback = announcementReadFeedback;
  final showHeading =
      !ready ||
      announcement != null ||
      (announcementFeedback == null && rallyFallback == null);
  final heading = ready
      ? announcement?.title ?? t(statusCopy().$1)
      : activityReadHeading(context, status, reader);
  final headlineStyle = TextStyle(
    fontSize: ready ? 44 : 26,
    height: 1.12,
    fontWeight: FontWeight.w700,
    color: colors.textPrimary,
  );
  final headline = Text(heading, style: headlineStyle);
  final labelStyle = TextStyle(fontSize: 13, color: colors.textSecondary);
  final label = announcement == null
      ? ''
      : [
          t('announcement'),
          announcement.attribution,
        ].where((s) => s.isNotEmpty).join(' · ');
  List<Widget> statusActions() => [
    const SizedBox(height: 16),
    Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (reader?.retryAfterSeconds != null)
          const ActivityDisabledRetry(Key('activity-retry'))
        else if (activityReadRetry(status, reader) case final retry?)
          StarBridgeActionButton(
            controlKey: const Key('activity-retry'),
            kind: StarBridgeActionKind.secondary,
            onActivate: (_) => retry(),
            child: Text(t('retry')),
          ),
        ?announcementAction,
        if (history case final history?)
          TextButton(
            onPressed: history,
            child: Text('${t('allAnnouncements')} ›'),
          ),
      ],
    ),
  ];

  if (announcement != null) {
    return ActivityAnnouncementColumn(
      spacing: announcementFeedback == null ? 0 : 12,
      before: [
        Text(label, style: labelStyle),
        if (announcement.open case final open?)
          InkWell(onTap: open, child: headline)
        else
          headline,
        const SizedBox(height: 12),
      ],
      text: announcement.body,
      style: TextStyle(color: colors.textSecondary),
      expandLabel: t('announcementExpand'),
      collapseLabel: t('announcementCollapse'),
      after: [
        ?announcementFeedback,
        if (ready && history != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: history,
              child: Text('${t('allAnnouncements')} ›'),
            ),
          ),
        if (!ready) ...statusActions(),
        ?rallyFallback,
        ?rallyStart,
        if (ready) ?announcementAction,
      ],
    );
  }
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: announcementFeedback == null ? 0 : 12,
    children: [
      if (showHeading) headline,
      if (detail != null && showHeading) ...[
        const SizedBox(height: 12),
        Text(
          t(detail),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.textSecondary),
        ),
      ],
      ?announcementFeedback,
      // Without an announcement the read status keeps the stage; its actions
      // share one row instead of stacking.
      if (!ready) ...statusActions(),
      ?rallyFallback,
      ?rallyStart,
      if (ready) ?announcementAction,
    ],
  );
}
