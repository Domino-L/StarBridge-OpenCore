import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../shared/clock_field.dart';
import '../../shared/time_zone_label.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_layout.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_person.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_reminder.dart';
import 'organization_event_roster.dart';
import 'organization_holo.dart' show OrganizationHoloBorder;
import 'organization_poll_actions.dart';

export 'organization_event_roster.dart' show EventRoster, EventRosterDialog;

String eventRange(OrganizationEvent event, DateTime Function(DateTime) wall) =>
    '${activityClock(wall(event.started))}${event.durationMinutes == null ? '' : '–${activityClock(wall(event.ends))}'}';

String eventZone(
  BuildContext context,
  OrganizationEvent event, {
  bool shelf = false,
}) {
  final wall = OrganizationActivityTime.of(context);
  final locale = Localizations.maybeLocaleOf(context);
  final local = wall(event.started);
  final viewerOffset = DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
    local.millisecond,
    local.microsecond,
  ).difference(event.started.toUtc());
  final offset = event.zoneOffsetMinutes == null
      ? activityZoneOffset(event.timeZone)
      : Duration(minutes: event.zoneOffsetMinutes!);
  final different = offset != null && offset != viewerOffset;
  final zone = event.zoneSource == 'ORGANIZATION'
      ? 'organization'
      : 'organizer';
  final variant = !different ? 'base' : (shelf ? 'range' : 'viewer');
  return activityStringOf(context, 'activity.zone.$zone.$variant', {
    'zone': offset == null
        ? timeZoneLabel(context, event.timeZone)
        : activityOffsetLabel(offset, locale),
    if (offset != null && different)
      'range': eventRange(event, (time) => time.toUtc().add(offset)),
    'viewer': activityOffsetLabel(viewerOffset, locale),
  });
}

class EventClock extends StatelessWidget {
  const EventClock(
    this.value, {
    required this.size,
    required this.stroke,
    this.progress = 0,
    this.solid = false,
    this.cancelled = false,
    this.cancelledOpacity = .4,
    this.dim = false,
    super.key,
  });

  final String value;
  final double size, stroke, progress, cancelledOpacity;
  final bool solid, cancelled, dim;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    const ice = OrganizationActivityPalette.eventClockLight;
    final style = TextStyle(
      fontFamily: 'Rajdhani',
      fontSize: size,
      height: .9,
      fontWeight: FontWeight.w700,
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: size * .075),
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.skewX(-9 * math.pi / 180),
          child: Opacity(
            opacity: cancelled ? cancelledOpacity : 1,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  style: solid
                      ? style.copyWith(color: ice)
                      : style.copyWith(
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = stroke
                            ..color = dim ? ice.withValues(alpha: .5) : ice,
                        ),
                ),
                if (progress > 0 && !solid && !cancelled)
                  ExcludeSemantics(
                    child: ClipRect(
                      clipper: _ClockFill(progress),
                      child: ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: OrganizationActivityPalette
                            .eventClockGlow
                            .createShader,
                        child: Text(
                          value,
                          maxLines: 1,
                          style: style.copyWith(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                if (cancelled)
                  Positioned(
                    left: 0,
                    right: 0,
                    child: Transform.rotate(
                      angle: -4 * math.pi / 180,
                      child: ColoredBox(
                        key: const Key('activity-event-day-strike'),
                        color: colors.textPrimary,
                        child: SizedBox(
                          height: ActivityMetrics.of(context)(
                            ActivityPx.eventStrike,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ClockFill extends CustomClipper<Rect> {
  const _ClockFill(this.progress);
  final double progress;
  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, size.height * (1 - progress), size.width, size.height);
  @override
  bool shouldReclip(_ClockFill oldClipper) => oldClipper.progress != progress;
}

class OrganizationEventView extends StatelessWidget {
  const OrganizationEventView({
    required this.event,
    required this.now,
    required this.reader,
    required this.actions,
    this.weekCount = 0,
    this.readOnly = false,
    this.open,
    this.edit,
    this.manage,
    super.key,
  });

  final OrganizationEvent event;
  final DateTime now;
  final OrganizationActivityReader reader;
  final PollActions actions;
  final int weekCount;
  final bool readOnly;
  final VoidCallback? open, edit, manage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: actions,
    builder: (context, _) {
      final s = ActivityMetrics.of(context);
      final colors = context.tokens.colors;
      final wall = OrganizationActivityTime.of(context);
      final locale = Localizations.maybeLocaleOf(context);
      final phase = event.phase(now);
      final soon = phase == EventPhase.soon;
      final running = phase == EventPhase.running;
      final compact = OrganizationActivitySizing.isCompact(context);
      final start = wall(event.started);
      final historical = readOnly || phase == EventPhase.past;
      final signup = !historical && event.signupOpen(now);
      final minutes = (event.started.difference(now).inSeconds / 60).ceil();
      final remaining = activityStringOf(context, 'activity.event.startsIn', {
        'count': minutes,
      });
      final location = [
        event.location,
        event.notes,
      ].nonNulls.where((text) => text.isNotEmpty).join('  │  ');
      final previous = event.previousStart;
      final shifted = previous != null && phase != EventPhase.past;
      final ready = !actions.busy && !actions.uncertain;
      final window = eventRange(event, wall);
      final gap = s(ActivityPx.stageGap);
      final statusStyle = TextStyle(
        fontSize: s(ActivityPx.shelfLabel),
        color: soon || running ? colors.stateAccent : colors.textSecondary,
      );

      return Column(
        key: ValueKey('event-stage:${event.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: gap / 2,
        children: [
          // Edit and manage sit right after the status line, not at the far
          // edge of the stage where they read as stray marks.
          Wrap(
            spacing: gap / 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Text.rich(
                  event.cancelled
                      ? eventCancellation(context, event, statusStyle)
                      : running
                      ? TextSpan(
                          text: activityStringOf(
                            context,
                            event.durationMinutes == null
                                ? 'activity.event.running'
                                : 'activity.event.runningUntil',
                            {
                              'count': now.difference(event.started).inMinutes,
                              'time': activityClock(wall(event.ends)),
                            },
                          ),
                        )
                      : localizedActivityPerson(
                          context,
                          soon
                              ? 'activity.event.soonHeading'
                              : 'activity.event.heading',
                          event.authorName,
                          reference: event.authorRef,
                          sourceRef: event.profileSourceRef,
                          activitySource: event.activitySource,
                          style: statusStyle,
                          args: {'count': weekCount},
                        ),
                  style: statusStyle,
                ),
              ),
              if (shifted && !event.cancelled)
                Text(
                  activityStringOf(context, 'activity.event.rescheduled'),
                  style: TextStyle(color: colors.warning),
                ),
              if (!historical && edit != null)
                _StageLink(
                  key: const Key('activity-event-edit'),
                  onPressed: ready ? edit : null,
                  label: activityStringOf(context, 'activity.event.edit'),
                ),
              if (!historical && manage != null)
                _StageLink(
                  key: const Key('activity-event-manage'),
                  onPressed: ready ? manage : null,
                  label: event.cancelled
                      ? activityStringOf(context, 'activity.event.delete')
                      : activityStringOf(
                          context,
                          'activity.event.cancelAction',
                        ),
                ),
            ],
          ),
          InkWell(
            onTap: open,
            child: Text(
              event.title,
              maxLines: historical ? null : 2,
              overflow: historical ? null : TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: s(ActivityPx.stageTitle),
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),
          // The clock keeps the width it had beside the old countdown text.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: .6,
              child: EventClock(
                activityClock(start),
                size: s(
                  compact
                      ? ActivityPx.eventCompactClock
                      : ActivityPx.eventClock,
                ),
                stroke: s(ActivityPx.eventClockStroke),
                progress: soon ? event.progress(now) : 0,
                solid: running,
                cancelled: event.cancelled,
              ),
            ),
          ),
          // The countdown joins the day line under the clock instead of
          // hanging off the clock's corner.
          Text.rich(
            TextSpan(
              text: activityStringOf(
                context,
                'activity.event.window.${event.cancelled
                    ? 'cancelled'
                    : phase == EventPhase.upcoming
                    ? 'upcoming'
                    : 'current'}.${event.durationMinutes == null ? 'start' : 'range'}',
                {
                  'date': activityDay(start, wall(now), locale),
                  'time': window,
                  if (phase == EventPhase.upcoming)
                    'remaining': clockDuration(context, minutes),
                },
              ),
              children: [
                if (soon)
                  TextSpan(
                    text: ' · $remaining',
                    style: TextStyle(color: colors.stateAccent),
                  ),
              ],
            ),
            key: const Key('activity-event-day'),
            style: TextStyle(
              fontSize: s(ActivityPx.eventInfo),
              fontWeight: FontWeight.w700,
            ),
          ),
          Text.rich(
            TextSpan(
              text: eventZone(context, event),
              children: [
                if (shifted && !event.cancelled)
                  TextSpan(
                    text: activityStringOf(context, 'activity.event.previousTime', {
                      'time':
                          '${activityDay(wall(previous), wall(now), locale)} ${activityClock(wall(previous))}'
                          '${event.previousDuration == null ? '' : '–${activityClock(wall(previous.add(Duration(minutes: event.previousDuration!))))}'}',
                    }),
                    style: const TextStyle(
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
              ],
            ),
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: s(ActivityPx.shelfLabel),
            ),
          ),
          if (location.isNotEmpty)
            Text(
              location,
              maxLines: historical ? null : 1,
              overflow: historical ? null : TextOverflow.ellipsis,
              style: TextStyle(fontSize: s(ActivityPx.eventMeta)),
            ),
          if (event.cancelled)
            Text(
              activityStringOf(context, 'activity.event.cancellationNotice', {
                'count': event.goingAtCancellation ?? event.going,
              }),
            )
          else ...[
            if (signup)
              Wrap(
                spacing: gap,
                runSpacing: gap / 2,
                children: [
                  if (event.response == null || event.joined)
                    FilledButton(
                      key: const Key('activity-event-going'),
                      onPressed: ready && !event.joined && !event.full
                          ? () => actions.submit(
                              activityEventSignup,
                              event.signup(EventResponse.going),
                            )
                          : null,
                      style: eventActionStyle(context, selected: event.joined),
                      child: Text(
                        _choice(
                          context,
                          EventResponse.going,
                          event.joined
                              ? activityStringOf(
                                  context,
                                  'activity.event.joined',
                                )
                              : event.full
                              ? activityStringOf(context, 'activity.event.full')
                              : activityStringOf(
                                  context,
                                  'activity.event.join',
                                ),
                        ),
                      ),
                    )
                  else
                    FilledButton(
                      onPressed: null,
                      style: eventActionStyle(context, selected: true),
                      child: Text(
                        activityStringOf(
                          context,
                          'activity.event.declinedSelected',
                        ),
                      ),
                    ),
                  OutlinedButton(
                    key: const Key('activity-event-response'),
                    style: eventActionStyle(context, outline: true),
                    onPressed:
                        ready &&
                            (event.response != EventResponse.declined ||
                                !event.full)
                        ? () => actions.submit(
                            activityEventSignup,
                            event.signup(
                              event.response == EventResponse.declined
                                  ? EventResponse.going
                                  : EventResponse.declined,
                            ),
                          )
                        : null,
                    child: Text(
                      event.response == EventResponse.declined
                          ? _choice(
                              context,
                              EventResponse.going,
                              event.full
                                  ? activityStringOf(
                                      context,
                                      'activity.event.full',
                                    )
                                  : activityStringOf(
                                      context,
                                      'activity.event.switchToGoing',
                                    ),
                            )
                          : _choice(
                              context,
                              EventResponse.declined,
                              event.joined
                                  ? activityStringOf(
                                      context,
                                      'activity.event.switchToDeclined',
                                    )
                                  : activityStringOf(
                                      context,
                                      'activity.event.decline',
                                    ),
                            ),
                    ),
                  ),
                ],
              ),
            Text.rich(
              TextSpan(
                children: [
                  if (event.response != null)
                    TextSpan(
                      text:
                          '${activityStringOf(context, event.joined ? 'activity.event.youGoing' : 'activity.event.youDeclined')} · ',
                      style: TextStyle(
                        color: event.joined
                            ? colors.success
                            : colors.textSecondary,
                      ),
                    ),
                  TextSpan(
                    text: eventAttendance(
                      context,
                      event,
                      now,
                      includeResponse: false,
                    ),
                  ),
                ],
              ),
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: s(ActivityPx.eventMeta),
              ),
            ),
            if (!historical &&
                event.joined &&
                (soon || phase == EventPhase.upcoming))
              EventReminderSwitch(
                key: ValueKey((reader.epoch, event.id)),
                model: actions.reminderFor(event.id),
              ),
            EventRoster(
              event: event,
              reader: reader,
              compact: compact,
              showAll: historical,
            ),
          ],
          if (!historical && actions.error != null)
            EventWriteFeedback(actions: actions, eventId: event.id),
        ],
      );
    },
  );

  String _choice(BuildContext context, EventResponse response, String label) =>
      actions.busy &&
          actions.pendingEvent == event.id &&
          actions.pendingResponse == response
      ? activityStringOf(context, 'activity.common.submitting')
      : label;
}

ButtonStyle eventActionStyle(
  BuildContext context, {
  bool selected = false,
  bool outline = false,
}) {
  final colors = context.tokens.colors;
  final s = ActivityMetrics.of(context);
  final shape = OrganizationHoloBorder(cut: s(ActivityPx.buttonCut));
  final size = Size(0, s(ActivityPx.buttonHeight));
  final padding = EdgeInsets.symmetric(horizontal: s(ActivityPx.buttonInset));
  return outline
      ? OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: size,
          padding: padding,
          foregroundColor: colors.textPrimary,
          side: BorderSide(color: colors.textSecondary),
        )
      : FilledButton.styleFrom(
          shape: shape,
          minimumSize: size,
          padding: padding,
          foregroundColor: OrganizationActivityPalette.onAccent,
          backgroundColor: colors.accent,
          disabledBackgroundColor: selected
              ? colors.textPrimary
              : OrganizationActivityPalette.eventDisabledFill,
          disabledForegroundColor: selected
              ? OrganizationActivityPalette.fieldFill
              : colors.textDisabled,
        );
}

class ActivityScheduleDialogViewport extends StatelessWidget {
  const ActivityScheduleDialogViewport({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQueryData.fromView(View.of(context)).size.width;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: child,
      ),
    );
  }
}

String eventAttendance(
  BuildContext context,
  OrganizationEvent event,
  DateTime now, {
  bool includeResponse = true,
}) {
  final wall = OrganizationActivityTime.of(context);
  return [
    if (includeResponse && event.joined)
      activityStringOf(context, 'activity.event.youGoing'),
    if (includeResponse && event.response == EventResponse.declined)
      activityStringOf(context, 'activity.event.youDeclined'),
    if (!now.isBefore(event.started))
      activityStringOf(context, 'activity.event.listStarted')
    else if (!now.isBefore(event.closes))
      activityStringOf(context, 'activity.event.listClosedAt', {
        'time': activityClock(wall(event.closes)),
      })
    else ...[
      if (event.capacity case final capacity?)
        activityStringOf(context, 'activity.event.capacity', {
          'going': event.going,
          'capacity': capacity,
        })
      else
        activityStringOf(context, 'activity.event.goingTotal', {
          'count': event.going,
        }),
      if (event.full)
        activityStringOf(context, 'activity.event.fullNote')
      else
        activityStringOf(context, 'activity.event.signupUntil', {
          'time': activityClock(wall(event.closes)),
        }),
    ],
    if (event.previousStart != null && event.phase(now) != EventPhase.past)
      activityStringOf(context, 'activity.event.rescheduleNotice'),
  ].join(' · ');
}

class EventWriteFeedback extends StatelessWidget {
  const EventWriteFeedback({
    required this.actions,
    this.eventId,
    this.onRetry,
    super.key,
  });
  final VoidCallback? onRetry;
  final PollActions actions;
  final String? eventId;

  @override
  Widget build(BuildContext context) {
    if (actions.error == null) return const SizedBox.shrink();
    if (eventId != null &&
        actions.pendingEvent != null &&
        actions.pendingEvent != eventId) {
      return const SizedBox.shrink();
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          actions.error == 'conflict'
              ? activityStringOf(context, 'activity.event.conflict')
              : eventErrorText(context, actions.error!),
        ),
        if (actions.uncertain) ...[
          TextButton(
            onPressed: actions.refresh,
            child: Text(activityStringOf(context, 'activity.common.refresh')),
          ),
          if (actions.canRetry)
            TextButton(
              onPressed: onRetry ?? actions.retry,
              child: Text(
                activityStringOf(context, 'activity.common.retrySubmit'),
              ),
            ),
        ],
      ],
    );
  }
}

/// A small text action on the stage's status line ("编辑日程 ›").
class _StageLink extends StatelessWidget {
  const _StageLink({required this.label, this.onPressed, super.key});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: context.tokens.colors.accent,
        minimumSize: const Size(0, 24),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: s(ActivityPx.shelfLabel)),
      ),
      child: Text(label),
    );
  }
}
