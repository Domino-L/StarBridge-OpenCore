import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../communities/community_workspace_copy.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_directory.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_shelf_states.dart';

/// The copy keys (title, detail) for a read status.
(String, String?) activityStatusCopy(
  OrganizationActivityStatus status, {
  bool? automaticRetry,
}) => switch (status) {
  OrganizationActivityStatus.loading => ('loading', null),
  OrganizationActivityStatus.ready ||
  OrganizationActivityStatus.notOffered => ('empty', 'emptyHelp'),
  OrganizationActivityStatus.unavailable => (
    'unavailable',
    automaticRetry == true ? 'retryHelp' : null,
  ),
  OrganizationActivityStatus.upgrade => ('upgrade', 'upgradeHelp'),
  OrganizationActivityStatus.signIn ||
  OrganizationActivityStatus.notAllowed => ('loading', null),
};

/// The headline for a read that is not ready.
String activityReadHeading(
  BuildContext context,
  OrganizationActivityStatus status,
  OrganizationActivityReader? reader,
) =>
    activityReadWaitLabel(context, reader) ??
    switch (status) {
      OrganizationActivityStatus.signIn => AppStrings.of(
        context,
      ).text('startup.reauthorizationRequired'),
      OrganizationActivityStatus.notAllowed => workspaceText(
        context,
        'notAllowed',
      ),
      _ => activityText(context, activityStatusCopy(status).$1),
    };

String? activityReadWaitLabel(
  BuildContext context,
  OrganizationActivityReader? reader,
) {
  if (reader?.retryAfterSeconds case final seconds?) {
    return activityStringOf(context, 'activity.read.wait', {
      'seconds': seconds,
    });
  }
  if (reader?.refreshing == true) {
    return activityStringOf(context, 'activity.read.refreshing');
  }
  if (reader?.menuWaiting == true) {
    return activityStringOf(context, 'activity.read.menu');
  }
  return null;
}

class ActivityDisabledRetry extends StatelessWidget {
  const ActivityDisabledRetry(this.controlKey, {super.key});

  final Key controlKey;

  @override
  Widget build(BuildContext context) => StarBridgeActionButton(
    controlKey: controlKey,
    kind: StarBridgeActionKind.secondary,
    onActivate: null,
    child: Text(activityText(context, 'retry')),
  );
}

Widget activityWithReadFeedback(
  BuildContext context,
  OrganizationActivityReader? reader,
  Widget body,
) => LayoutBuilder(
  builder: (context, constraints) => Column(
    mainAxisSize: constraints.hasBoundedHeight
        ? MainAxisSize.max
        : MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (reader?.status == OrganizationActivityStatus.ready &&
          (reader?.retryAfterSeconds != null || reader?.refreshing == true))
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(activityReadWaitLabel(context, reader)!),
            const ActivityDisabledRetry(Key('activity-retry')),
          ],
        ),
      // Embedded scroll views leave height unbounded. The activity layout
      // supplies its own fallback height there; only fill a bounded viewport.
      if (constraints.hasBoundedHeight) Expanded(child: body) else body,
    ],
  ),
);

/// The shelves while the activity read is not ready.
///
/// The schedule and poll shelves each keep their place: a pending read shows
/// breathing rows, a failed one the real reason ([heading], [detailKey]) and
/// its own retry. The teams shelf does not depend on the read.
List<Widget> activityReadStatusShelves(
  BuildContext context, {
  required bool loading,
  required String heading,
  String? detailKey,
  VoidCallback? retry,
  bool retryDisabled = false,
}) {
  // "没读到" marks the row as this shelf's state, so it never reads as a
  // second copy of the stage heading.
  final reason = [
    activityStringOf(context, 'activity.directory.readFailed', {
      'reason': heading,
    }),
    if (detailKey != null) activityText(context, detailKey),
  ].join(' · ');
  return [
    for (final id in const ['schedule', 'poll'])
      loading
          ? ActivityShelfSkeleton(id)
          : ActivityShelfFailure(
              id,
              reason: reason,
              retry: retry,
              retryDisabled: retryDisabled,
            ),
    activityTeamsShelf(context).content,
  ];
}
