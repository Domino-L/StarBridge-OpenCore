import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../shared/clock_field.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_person.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_view.dart';
import 'organization_poll_actions.dart';

String eventSignupLabel(
  OrganizationEvent event,
  DateTime now, [
  Locale? locale,
]) {
  if (event.cancelled) {
    return activityString(locale, 'activity.event.cancelled');
  }
  if (!now.isBefore(event.started)) {
    return activityString(locale, 'activity.event.started');
  }
  if (!now.isBefore(event.closes)) {
    return activityString(locale, 'activity.event.signupClosed');
  }
  if (event.joined) return activityString(locale, 'activity.event.joined');
  if (event.full) return activityString(locale, 'activity.event.capacityFull');
  return event.response == EventResponse.declined
      ? activityString(locale, 'activity.event.switchToGoing')
      : activityString(locale, 'activity.event.join');
}

class EventQuickSignup extends StatelessWidget {
  const EventQuickSignup({
    required this.event,
    required this.now,
    required this.actions,
    super.key,
  });
  final OrganizationEvent event;
  final DateTime now;
  final PollActions actions;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: actions,
    builder: (context, _) {
      final colors = context.tokens.colors;
      final label = eventSignupLabel(
        event,
        now,
        Localizations.maybeLocaleOf(context),
      );
      final available = event.signupOpen(now) && !event.joined && !event.full;
      if (!available) {
        return Text(
          label,
          style: TextStyle(
            fontSize: ActivityMetrics.of(context)(ActivityPx.small),
            color: event.joined && !event.cancelled
                ? colors.success
                : colors.textSecondary,
          ),
        );
      }
      return TextButton(
        key: ValueKey('activity-event-quick-signup:${event.id}'),
        onPressed: actions.busy || actions.uncertain
            ? null
            : () => actions.submit(
                activityEventSignup,
                event.signup(EventResponse.going),
              ),
        child: Text(
          actions.busy &&
                  actions.pendingEvent == event.id &&
                  actions.pendingResponse == EventResponse.going
              ? activityStringOf(context, 'activity.common.submitting')
              : label,
        ),
      );
    },
  );
}

class OrganizationEventShelf extends StatelessWidget {
  const OrganizationEventShelf({
    required this.events,
    required this.now,
    required this.weekCount,
    required this.actions,
    required this.open,
    super.key,
  });
  final List<OrganizationEvent> events;
  final DateTime now;
  final int weekCount;
  final PollActions actions;
  final ValueChanged<OrganizationEvent> open;

  @override
  Widget build(BuildContext context) {
    final first = events.first;
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final wall = OrganizationActivityTime.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final phase = first.phase(now);
    final start = wall(first.started);
    final soon = phase == EventPhase.soon;
    final remaining = (first.started.difference(now).inSeconds / 60).ceil();
    final titleStyle = TextStyle(
      fontSize: s(ActivityPx.shelfLabel),
      color: soon ? colors.stateAccent : colors.textSecondary,
    );
    final title = switch (phase) {
      EventPhase.soon => TextSpan(
        text: activityStringOf(context, 'activity.event.startsIn', {
          'count': remaining,
        }),
      ),
      EventPhase.cancelled => eventCancellation(context, first, titleStyle),
      EventPhase.running => TextSpan(
        text: activityStringOf(context, 'activity.shelf.running'),
      ),
      _ => TextSpan(
        text: activityStringOf(context, 'activity.shelf.upcoming', {
          'date': activityDay(start, wall(now), locale),
          'remaining': clockDuration(context, remaining),
          'count': weekCount,
        }),
      ),
    };
    final previous = first.previousStart;
    return Column(
      key: const Key('activity-event-shelf'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => open(first),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text.rich(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
              Row(
                spacing: s(ActivityPx.stageGap),
                children: [
                  Flexible(
                    child: EventClock(
                      activityClock(start),
                      size: s(ActivityPx.eventShelfClock),
                      stroke: s(ActivityPx.eventShelfStroke),
                      cancelled: first.cancelled,
                      solid: phase == EventPhase.running,
                      progress: soon ? first.progress(now) : 0,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          first.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: s(ActivityPx.eventShelfTitle),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text.rich(
                          TextSpan(
                            children: [
                              localizedActivityPerson(
                                context,
                                'activity.shelf.by',
                                first.authorName,
                                reference: first.authorRef,
                                sourceRef: first.profileSourceRef,
                                activitySource: first.activitySource,
                                style: DefaultTextStyle.of(context).style,
                              ),
                              if (first.location case final location?)
                                TextSpan(text: ' · $location'),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text.rich(
                          TextSpan(
                            text: eventZone(context, first, shelf: true),
                            children: [
                              if (previous != null && !first.cancelled) ...[
                                TextSpan(
                                  text: activityStringOf(
                                    context,
                                    'activity.shelf.rescheduled',
                                  ),
                                  style: TextStyle(color: colors.warning),
                                ),
                                TextSpan(
                                  text: activityStringOf(
                                    context,
                                    'activity.event.previousTime',
                                    {'time': activityClock(wall(previous))},
                                  ),
                                  style: const TextStyle(
                                    decoration: TextDecoration.lineThrough,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: s(ActivityPx.small),
                            color: colors.textSecondary,
                          ),
                        ),
                        Text(
                          first.cancelled
                              ? activityStringOf(
                                  context,
                                  'activity.shelf.cancelledSummary',
                                  {
                                    'date': activityDay(
                                      start,
                                      wall(now),
                                      locale,
                                    ),
                                    'time': eventRange(first, wall),
                                    'count':
                                        first.goingAtCancellation ??
                                        first.going,
                                  },
                                )
                              : eventAttendance(context, first, now),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (first.signupOpen(now) && !first.full && !first.joined)
          EventQuickSignup(event: first, now: now, actions: actions),
        for (final (index, event) in events.skip(1).take(2).indexed)
          Padding(
            padding: EdgeInsets.only(
              left: index == 0 ? s(ActivityPx.eventShelfStep) : 0,
            ),
            child: Row(
              spacing: s(ActivityPx.gridGap),
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => open(event),
                    child: Text(
                      activityStringOf(context, 'activity.shelf.row', {
                        'date': activityDay(
                          wall(event.started),
                          wall(now),
                          locale,
                        ),
                        'time': activityClock(wall(event.started)),
                        'title': event.title,
                        'count': event.going,
                      }),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: event.cancelled ? colors.textSecondary : null,
                      ),
                    ),
                  ),
                ),
                EventQuickSignup(event: event, now: now, actions: actions),
              ],
            ),
          ),
        ListenableBuilder(
          listenable: actions,
          builder: (context, _) {
            final pending = actions.pendingEvent;
            return actions.error != null &&
                    (pending == null ||
                        events.any((event) => event.id == pending))
                ? EventWriteFeedback(actions: actions)
                : const SizedBox.shrink();
          },
        ),
      ],
    );
  }
}
