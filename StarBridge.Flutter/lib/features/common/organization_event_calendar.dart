import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_announcement_day.dart';
import 'organization_event.dart';
import 'organization_event_view.dart' show EventClock;
import 'organization_poll.dart';

String activityMonthName(int month, [Locale? locale]) =>
    activityMonth((month - 1) % 12 + 1, locale);

/// One thing written in a calendar day: a schedule, a time-poll candidate or
/// a time poll's deadline.
typedef _DayEntry = ({
  DateTime at,
  String title,
  String detail,
  Color? detailColor,
  bool cancelled,
  VoidCallback? open,
});

/// The month calendar of the all-events page (preview r13-10): seven columns
/// with hairlines on glass, each day listing what happens in it. Today is
/// cleared and outlined; days already past fade.
class ActivityEventCalendar extends StatelessWidget {
  const ActivityEventCalendar({
    required this.month,
    required this.events,
    required this.polls,
    this.announcementDays = const [],
    required this.now,
    required this.wall,
    required this.openEvent,
    required this.changeMonth,
    super.key,
  });

  final DateTime month;
  final List<OrganizationEvent> events;
  final Iterable<OrganizationPoll> polls;

  /// Days announcements are about (D520); empty before the server sends them.
  final List<ActivityAnnouncementDay> announcementDays;
  final DateTime now;
  final DateTime Function(DateTime) wall;
  final ValueChanged<OrganizationEvent> openEvent;
  final ValueChanged<int> changeMonth;

  Map<DateTime, List<_DayEntry>> _entries(BuildContext context) {
    final colors = context.tokens.colors;
    final days = <DateTime, List<_DayEntry>>{};
    void add(DateTime at, _DayEntry entry) {
      final local = wall(at);
      days
          .putIfAbsent(DateTime(local.year, local.month, local.day), () => [])
          .add(entry);
    }

    for (final event in events) {
      final past = event.phase(now) == EventPhase.past;
      add(event.started, (
        at: wall(event.started),
        title: event.title,
        detail: event.cancelled
            ? activityStringOf(context, 'activity.event.cancelled')
            : past
            ? activityStringOf(context, 'activity.event.attended', {
                'count': event.going,
              })
            : event.joined
            ? activityStringOf(context, 'activity.calendar.youJoined', {
                'count': event.going,
              })
            : activityStringOf(context, 'activity.event.goingTotal', {
                'count': event.going,
              }),
        detailColor: event.joined && !past && !event.cancelled
            ? colors.success
            : null,
        cancelled: event.cancelled,
        open: () => openEvent(event),
      ));
    }
    // D517: only time polls still open draw their candidates and deadline.
    for (final poll in polls) {
      if (!poll.schedule || !poll.closesAt.isAfter(now)) continue;
      for (final option in poll.options) {
        final start = option.startsAt;
        if (start == null) continue;
        add(start, (
          at: wall(start),
          title: activityStringOf(context, 'activity.calendar.pollDate', {
            'title': poll.title,
          }),
          detail: activityStringOf(context, 'activity.calendar.pollVotes', {
            'count': option.count,
          }),
          detailColor: null,
          cancelled: false,
          open: null,
        ));
      }
      add(poll.closesAt, (
        at: wall(poll.closesAt),
        title: activityStringOf(context, 'activity.calendar.pollDeadline'),
        detail: poll.title,
        detailColor: null,
        cancelled: false,
        open: null,
      ));
    }
    // D520: an announcement's days are whole days, listed first in each.
    final locale = Localizations.maybeLocaleOf(context);
    for (final entry in announcementDays) {
      final end = entry.endsOn;
      final range = end == null
          ? activityStringOf(context, 'activity.calendar.announcementDay')
          : activityString(locale, 'activity.calendar.announcementRange', {
              'startMonth': activityDateMonth(entry.startsOn, locale),
              'startDay': entry.startsOn.day,
              'endMonth': activityDateMonth(end, locale),
              'endDay': end.day,
            });
      for (final day in entry.days) {
        days.putIfAbsent(day, () => []).add((
          at: day,
          title: activityStringOf(context, 'activity.calendar.announcement', {
            'title': entry.text,
          }),
          detail: range,
          detailColor: null,
          cancelled: false,
          open: null,
        ));
      }
    }
    for (final list in days.values) {
      list.sort((left, right) => left.at.compareTo(right.at));
    }
    return days;
  }

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final locale = Localizations.maybeLocaleOf(context);
    final first = DateTime(month.year, month.month);
    final lead = first.weekday - 1;
    final today = wall(now);
    final todayKey = DateTime(today.year, today.month, today.day);
    final entries = _entries(context);
    final weeks =
        (lead + DateTime(month.year, month.month + 1, 0).day + 6) ~/ 7;
    final hair = Colors.white.withValues(alpha: .14);
    final previous = DateTime(month.year, month.month - 1);
    final next = DateTime(month.year, month.month + 1);
    Widget monthLink(String text, int offset) => TextButton(
      key: ValueKey('activity-calendar-month:$offset'),
      onPressed: () => changeMonth(offset),
      style: TextButton.styleFrom(
        foregroundColor: colors.textPrimary,
        minimumSize: Size.zero,
        padding: EdgeInsets.symmetric(horizontal: s((8.0, 10.0))),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // The theme's family keeps the CJK fallback.
        textStyle: activityButtonText(
          context,
          s((13.0, 16.5)),
        ).copyWith(fontWeight: offset == 0 ? FontWeight.w700 : FontWeight.w400),
      ),
      child: Text(text),
    );

    return Column(
      key: const Key('activity-event-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              monthLink('‹ ${activityMonthName(previous.month, locale)}', -1),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: s((8.0, 10.0))),
                child: Text(
                  activityMonthName(month.month, locale),
                  key: const Key('activity-calendar-month:0'),
                  style: activityButtonText(
                    context,
                    s((13.0, 16.5)),
                  ).copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              monthLink('${activityMonthName(next.month, locale)} ›', 1),
            ],
          ),
        ),
        SizedBox(height: s((10.0, 12.8))),
        Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: hair)),
          ),
          padding: EdgeInsets.only(bottom: s((8.0, 10.0))),
          child: Row(
            children: [
              for (var day = DateTime.monday; day <= DateTime.sunday; day++)
                Expanded(
                  child: Text(
                    activityString(locale, 'activity.date.column.$day'),
                    style: TextStyle(
                      fontSize: s((11.5, 14.7)),
                      color: colors.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: Column(
            children: [
              for (var row = 0; row < weeks; row++)
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var col = 0; col < 7; col++)
                        Expanded(
                          child: _CalendarDay(
                            day: DateTime(
                              month.year,
                              month.month,
                              1 + row * 7 + col - lead,
                            ),
                            month: month.month,
                            today: todayKey,
                            entries: entries,
                            hair: hair,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.day,
    required this.month,
    required this.today,
    required this.entries,
    required this.hair,
  });

  final DateTime day, today;
  final int month;
  final Map<DateTime, List<_DayEntry>> entries;
  final Color hair;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final inMonth = day.month == month;
    final isToday = day == today;
    final past = day.isBefore(today);
    final rows = inMonth ? entries[day] ?? const [] : const <_DayEntry>[];
    final small = TextStyle(fontSize: s((11.0, 14.0)));
    final cell = Container(
      key: ValueKey(
        'activity-calendar-day:${day.year}-${day.month}-${day.day}',
      ),
      decoration: BoxDecoration(
        color: isToday ? Colors.white.withValues(alpha: .08) : null,
        border: isToday
            ? Border.all(color: Colors.white.withValues(alpha: .85))
            : Border(
                right: BorderSide(color: hair),
                bottom: BorderSide(color: hair),
              ),
      ),
      padding: EdgeInsets.fromLTRB(
        s((10.0, 12.8)),
        s((8.0, 10.0)),
        s((6.0, 8.0)),
        0,
      ),
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${day.day}',
                  style: TextStyle(
                    fontFamily: 'Rajdhani',
                    fontSize: s((18.0, 23.0)),
                    fontWeight: FontWeight.w700,
                    color: inMonth ? colors.textPrimary : colors.textDisabled,
                  ),
                ),
                if (isToday) ...[
                  SizedBox(width: s((6.0, 7.7))),
                  Flexible(
                    child: Text(
                      activityStringOf(context, 'activity.date.today'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ],
            ),
            for (final entry in rows.take(2))
              InkWell(
                onTap: entry.open,
                child: Padding(
                  padding: EdgeInsets.only(top: s((4.0, 5.0))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.open == null
                            ? entry.title
                            : '${activityClock(entry.at)} ${entry.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(
                          fontWeight: FontWeight.w700,
                          decoration: entry.cancelled
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      Text(
                        entry.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: small.copyWith(
                          color: entry.detailColor ?? colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (rows.length > 2)
              Text(
                activityStringOf(context, 'activity.calendar.extra', {
                  'count': rows.length - 2,
                }),
                style: small.copyWith(color: colors.textSecondary),
              ),
          ],
        ),
      ),
    );
    // Days already past fade; today and later stay clear.
    return Opacity(opacity: inMonth && past ? .45 : 1, child: cell);
  }
}

/// The large hollow month beside the diagonal (r13-10), with the year and
/// this month's count of schedules and open time polls above it.
class ActivityCalendarMonthMark extends StatelessWidget {
  const ActivityCalendarMonthMark({
    required this.month,
    required this.reader,
    super.key,
  });

  final DateTime month;
  final OrganizationActivityReader reader;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final wall = OrganizationActivityTime.of(context);
    bool inMonth(DateTime at) {
      final local = wall(at);
      return local.year == month.year && local.month == month.month;
    }

    final events = reader.events.where((e) => inMonth(e.started)).length;
    final polls = reader.polls.active
        .where(
          (poll) =>
              poll.schedule &&
              poll.options.any(
                (option) =>
                    option.startsAt != null && inMonth(option.startsAt!),
              ),
        )
        .length;
    final small = TextStyle(
      fontSize: s((12.0, 15.4)),
      color: colors.textSecondary,
    );
    return Column(
      key: const Key('activity-calendar-month-mark'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          activityStringOf(context, 'activity.calendar.eventCount', {
            'count': events,
          }),
          style: small,
        ),
        if (polls > 0)
          Text(
            activityStringOf(context, 'activity.calendar.pollCount', {
              'count': polls,
            }),
            style: small,
          ),
        SizedBox(height: s((14.0, 18.0))),
        Text(
          activityStringOf(context, 'activity.date.year', {'year': month.year}),
          style: small,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            EventClock(
              '${month.month}',
              size: s((96.0, 123.0)),
              stroke: s(ActivityPx.eventClockStroke),
            ),
            SizedBox(width: s((8.0, 10.0))),
            Text(
              activityStringOf(context, 'activity.calendar.monthUnit'),
              style: TextStyle(
                fontSize: s((20.0, 25.6)),
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
