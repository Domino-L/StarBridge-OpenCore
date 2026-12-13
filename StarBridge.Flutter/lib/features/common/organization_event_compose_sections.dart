import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_radio_group.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_time.dart';
import 'organization_event_compose_fields.dart';
import 'organization_event_form_fields.dart';
import 'organization_poll.dart';
import 'organization_poll_compose_track.dart';

enum EventComposeDeadline { start, halfHour, hour, custom }

List<Widget> eventComposeSlotFields({
  required List<PollOption> slots,
  required Locale? locale,
  required int choice,
  required bool blocked,
  required bool names,
  required DateTime Function(DateTime) wall,
  required ValueChanged<int> select,
}) => [
  if (slots.length > 1) ...[
    Text(
      activityString(locale, 'activity.compose.tied', {
        'count': slots.first.count,
      }),
    ),
    StarBridgeRadioGroup<int>(
      value: choice,
      onChanged: blocked ? null : select,
      spacing: 0,
      tileLayout: true,
      options: [
        for (final (index, option) in slots.indexed)
          StarBridgeRadioOption(
            controlKey: ValueKey('event-convert-slot-$index'),
            value: index,
            title: eventComposePollTime(option, wall: wall, locale: locale),
            subtitle: eventComposePollLabel(
              option,
              locale: locale,
              names: names,
            ),
          ),
      ],
    ),
  ] else if (slots case [final option])
    Text(
      activityString(locale, 'activity.compose.winner', {
        'time': eventComposePollTime(option, wall: wall, locale: locale),
        'count': option.count,
      }),
    ),
];

Widget eventComposeCapacityDeadline(
  BuildContext context, {
  required double Function((double, double)) s,
  required Locale? locale,
  required bool blocked,
  required bool limited,
  required TextEditingController capacity,
  required String? Function() capacityError,
  required ValueChanged<bool> changeCapacity,
  required VoidCallback updateFields,
  required EventComposeDeadline deadline,
  required bool Function() started,
  required DateTime deadlineTime,
  required ValueChanged<EventComposeDeadline> changeDeadline,
  required String? Function() deadlineError,
  required Widget Function(BuildContext, bool, bool) customDeadline,
}) {
  final colors = context.tokens.colors;
  final gap = s(ActivityPx.eventComposeRowGap);
  return LayoutBuilder(
    builder: (context, box) {
      final groupGap = s(ActivityPx.eventComposeGroupGap);
      final wide = box.maxWidth >= s(ActivityPx.eventComposeWidth) * .75;
      final left = wide ? (box.maxWidth - groupGap) * .34 : box.maxWidth;
      return Wrap(
        spacing: groupGap,
        runSpacing: s(ActivityPx.eventComposeLabelTop),
        children: [
          SizedBox(
            width: left,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: s(ActivityPx.eventComposeLabelGap),
              children: [
                PollComposeTrack<bool>(
                  schedule: true,
                  s: s,
                  keyPrefix: 'event-capacity',
                  labelWidget: eventFormLabel(
                    context,
                    activityString(locale, 'activity.compose.capacity'),
                  ),
                  options: {
                    false: activityString(locale, 'activity.compose.unlimited'),
                    true: activityString(locale, 'activity.compose.limited'),
                  },
                  value: limited,
                  changed: blocked ? null : changeCapacity,
                  detail: limited
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: gap,
                          children: [
                            SizedBox(
                              width: s(ActivityPx.eventComposeCapacityWidth),
                              child: eventComposeField(
                                context,
                                null,
                                'event-compose-capacity',
                                capacity,
                                blocked,
                                onChanged: (_) => updateFields(),
                                max: 3,
                                number: true,
                                invalid: capacityError() != null,
                              ),
                            ),
                            Text(
                              activityString(
                                locale,
                                'activity.compose.peopleUnit',
                              ),
                              style: eventFormHintStyle(context),
                            ),
                          ],
                        )
                      : null,
                ),
                if (capacityError() case final error?)
                  Text(
                    error,
                    style: eventFormHintStyle(context, color: colors.danger),
                  ),
              ],
            ),
          ),
          SizedBox(
            width: wide ? box.maxWidth - groupGap - left : box.maxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: s(ActivityPx.eventComposeLabelGap),
              children: [
                PollComposeTrack<EventComposeDeadline>(
                  schedule: true,
                  s: s,
                  keyPrefix: 'event-deadline',
                  // Keep the key prefix used before the enum was extracted.
                  optionKeySuffix: (option) => '_Deadline.${option.name}',
                  labelWidget: eventFormLabel(
                    context,
                    activityString(locale, 'activity.compose.deadline'),
                  ),
                  options: {
                    EventComposeDeadline.start: activityString(
                      locale,
                      'activity.compose.deadlineStart',
                    ),
                    EventComposeDeadline.halfHour: activityString(
                      locale,
                      'activity.compose.deadlineHalfHour',
                    ),
                    EventComposeDeadline.hour: activityString(
                      locale,
                      'activity.compose.deadlineHour',
                    ),
                    EventComposeDeadline.custom: activityString(
                      locale,
                      'activity.compose.custom',
                    ),
                  },
                  value: deadline,
                  changed: blocked || started() ? null : changeDeadline,
                  detail: Text(
                    started()
                        ? activityString(
                            locale,
                            'activity.compose.deadlineLocked',
                          )
                        : activityString(locale, 'activity.compose.closesAt', {
                            'time': activityClock(deadlineTime),
                          }),
                    style: eventFormHintStyle(context),
                  ),
                ),
                if (deadline == EventComposeDeadline.custom)
                  customDeadline(
                    context,
                    blocked || started(),
                    deadlineError() != null,
                  ),
                if (deadlineError() case final error?)
                  Text(
                    error,
                    style: eventFormHintStyle(context, color: colors.danger),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
