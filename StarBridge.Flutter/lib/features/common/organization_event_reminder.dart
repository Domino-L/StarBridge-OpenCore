import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_switch.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_time.dart';
import 'organization_poll_actions.dart';

String eventErrorText(BuildContext context, String code) =>
    pollErrorText(code, Localizations.maybeLocaleOf(context));

class EventReminderSwitch extends StatefulWidget {
  const EventReminderSwitch({required this.model, super.key});

  final PollReminder model;

  @override
  State<EventReminderSwitch> createState() => _EventReminderSwitchState();
}

class _EventReminderSwitchState extends State<EventReminderSwitch> {
  @override
  void initState() {
    super.initState();
    // A reopened control keeps the pending write until the viewer reads back.
    if (!widget.model.uncertain) unawaited(widget.model.read());
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final reminded = model.remindedAt;
        final wall = OrganizationActivityTime.of(context);
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StarBridgeSwitch(
              controlKey: const Key('activity-event-reminder'),
              label: activityStringOf(context, 'activity.reminder.toggle'),
              value: model.enabled && model.globalEnabled,
              onChanged:
                  model.busy ||
                      model.uncertain ||
                      !model.available ||
                      !model.globalEnabled
                  ? null
                  : model.setEnabled,
            ),
            Text(activityStringOf(context, 'activity.reminder.toggle')),
            Text(
              ' · ${!model.globalEnabled
                  ? activityStringOf(context, 'activity.reminder.disabled')
                  : reminded == null
                  ? activityStringOf(context, 'activity.reminder.enabled')
                  : activityStringOf(context, 'activity.reminder.sent', {'time': activityClock(wall(reminded))})}',
            ),
            if (model.uncertain && !model.busy) ...[
              Text(eventErrorText(context, 'ACTIVITY_WRITE_RESULT_UNKNOWN')),
              TextButton(
                onPressed: model.busy ? null : model.read,
                child: Text(
                  activityStringOf(context, 'activity.reminder.refresh'),
                ),
              ),
              if (model.canRetry)
                TextButton(
                  onPressed: model.retry,
                  child: Text(
                    activityStringOf(context, 'activity.reminder.retry'),
                  ),
                ),
            ] else if (model.errorText(Localizations.maybeLocaleOf(context))
                case final error?)
              Text(error),
          ],
        );
      },
    );
  }
}
