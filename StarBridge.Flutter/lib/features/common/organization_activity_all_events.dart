import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_directory.dart';
import 'organization_activity_layout.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_person.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_calendar.dart';
import 'organization_event_history.dart';
import 'organization_event_shelf.dart';
import 'organization_poll.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_view.dart';

typedef ActivityCurrentItem = ({
  String id,
  String kind,
  String title,
  String? status,
  OrganizationEvent? cancelledEvent,
  VoidCallback? open,
});

List<ActivityCurrentItem> activityCurrentItems({
  required List<ActivityShelf> shelves,
  required OrganizationEvent? event,
  required OrganizationPoll? poll,
  required VoidCallback? rally,
  required String? announcement,
  required DateTime now,
  required DateTime Function(DateTime) wall,
  Locale? locale,
}) {
  String time(DateTime instant) {
    final local = wall(instant);
    return '${activityDay(local, wall(now), locale)} ${activityClock(local)}';
  }

  ActivityCurrentItem schedule(OrganizationEvent event, VoidCallback? open) => (
    id: 'event:${event.id}',
    kind: activityString(locale, 'activity.directory.eventTime', {
      'time': time(event.started),
    }),
    title: event.title,
    status: event.cancelled
        ? null
        : [
            if (event.joined) activityString(locale, 'activity.event.youGoing'),
            event.capacity == null
                ? activityString(locale, 'activity.event.people', {
                    'count': event.going,
                  })
                : activityString(locale, 'activity.event.capacity', {
                    'going': event.going,
                    'capacity': event.capacity!,
                  }),
          ].join(' · '),
    cancelledEvent: event.cancelled ? event : null,
    open: open,
  );

  ActivityCurrentItem vote(OrganizationPoll poll, VoidCallback? open) => (
    id: 'poll:${poll.id}',
    kind: activityString(locale, 'activity.directory.pollTime', {
      'time': time(poll.closesAt),
    }),
    title: poll.title,
    status: [
      activityString(locale, 'activity.poll.votedCount', {
        'count': poll.voterCount,
      }),
      activityString(
        locale,
        poll.hasVoted
            ? 'activity.poll.youVoted'
            : 'activity.poll.youHaveNotVoted',
      ),
    ].join(' · '),
    cancelledEvent: null,
    open: open,
  );

  return [
    if (event != null)
      schedule(event, null)
    else if (poll != null)
      vote(poll, null)
    else if (rally != null)
      (
        id: 'rally',
        kind: activityString(locale, 'activity.directory.rally'),
        title: activityString(locale, 'activity.directory.fleetRally'),
        status: null,
        cancelledEvent: null,
        open: rally,
      )
    else if (announcement case final title?)
      (
        id: 'announcement',
        kind: activityString(locale, 'activity.directory.announcement'),
        title: title,
        status: null,
        cancelledEvent: null,
        open: null,
      ),
    for (final shelf in shelves)
      switch (shelf.content) {
        OrganizationEventShelf(:final events) => schedule(
          events.first,
          shelf.open,
        ),
        OrganizationPollView(:final poll) => vote(poll, shelf.open),
        ActivityShelfPlaceholder(:final detail) => (
          id: shelf.id,
          kind: shelf.label,
          title: detail,
          status: null,
          cancelledEvent: null,
          open: shelf.open,
        ),
        _ => (
          id: shelf.id,
          kind: shelf.label,
          title: shelf.label,
          status: null,
          cancelledEvent: null,
          open: shelf.open,
        ),
      },
  ];
}

class ActivityAllEventsDeck extends StatelessWidget {
  const ActivityAllEventsDeck({
    required this.back,
    required this.current,
    required this.reader,
    required this.actions,
    required this.stamp,
    this.calendar = false,
    this.monthShown,
    super.key,
  });

  final VoidCallback back;

  /// Opened from "日历 ›": starts on the month calendar.
  final bool calendar;
  final ValueNotifier<DateTime?>? monthShown;
  final List<ActivityCurrentItem> current;
  final OrganizationActivityReader reader;
  final PollActions actions;
  final ActivityReadStamp stamp;

  // The left list gives the calendar's month mark room whenever the month
  // shows, also after "看月历 ›" inside the page.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([?monthShown]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final s = ActivityMetrics.of(context);
      final colors = context.tokens.colors;
      final narrow = box.maxWidth < 800;
      final middle = !narrow && box.maxWidth < 1200;
      final width = box.maxWidth;
      final height = box.maxHeight + s(ActivityPx.footerHeight);
      final geometry = _HistoryGlassGeometry(
        width,
        height,
        middle,
        footerTop: box.maxHeight,
      );
      final inset = s(ActivityPx.headingInset);
      final sectionTop = math.min(
        box.maxHeight,
        math.max(
          s(ActivityPx.headingTop) + s(ActivityPx.stageButtonHeight),
          height * ActivityPx.allEventsHeadingY,
        ),
      );
      final leftInset = s(ActivityPx.allEventsCurrentInset);
      final rightStart = middle
          ? geometry.start + s(ActivityPx.eventListGap)
          : width * ActivityPx.allEventsListStart;
      final rightEnd = width * ActivityPx.allEventsListEnd;
      final history = OrganizationEventHistory(
        key: ValueKey(stamp),
        reader: reader,
        actions: actions,
        stamp: stamp,
        onInvalidated: back,
        initialMonth: calendar,
        monthShown: monthShown,
      );
      final header = Padding(
        padding: EdgeInsets.fromLTRB(inset, s(ActivityPx.headingTop), inset, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                activityStringOf(context, 'activity.directory.allEvents'),
                style: TextStyle(
                  fontSize: s(ActivityPx.panelHeading),
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            OutlinedButton(
              key: const Key('activity-all-events-back'),
              onPressed: back,
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.textPrimary,
                side: const BorderSide(color: Colors.white38),
                shape: const RoundedRectangleBorder(),
                minimumSize: Size(0, s(ActivityPx.stageButtonHeight)),
                padding: EdgeInsets.symmetric(
                  horizontal: s(ActivityPx.footerItemInset),
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: activityButtonText(
                  context,
                  s(ActivityPx.allEventsDetail),
                ),
              ),
              child: Text(
                activityStringOf(context, 'activity.directory.backToCurrent'),
              ),
            ),
          ],
        ),
      );
      return Material(
        key: const Key('activity-all-events-page'),
        type: MaterialType.transparency,
        child: narrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        s(ActivityPx.allEventsSectionGap),
                        inset,
                        0,
                      ),
                      child: history,
                    ),
                  ),
                ],
              )
            : Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _HistoryGlass(
                        geometry,
                        stroke: s(ActivityPx.eventListStroke),
                        highlight: s(ActivityPx.glassHighlight),
                      ),
                    ),
                  ),
                  Positioned(
                    top: sectionTop,
                    bottom: 0,
                    left: 0,
                    width: geometry.start,
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: s(ActivityPx.allEventsCurrentRuleTop),
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(
                                left: leftInset,
                                right: s(ActivityPx.allEventsSectionGap),
                              ),
                              child: ActivityHistorySectionLabel(
                                activityStringOf(
                                  context,
                                  'activity.directory.current',
                                ),
                                activityStringOf(
                                  context,
                                  'activity.directory.currentHint',
                                ),
                              ),
                            ),
                          ),
                          for (final (index, item)
                              in current
                                  .take(
                                    middle || monthShown?.value != null ? 3 : 4,
                                  )
                                  .indexed)
                            _CurrentRow(
                              item: item,
                              inset: leftInset,
                              edge: math.max(
                                leftInset,
                                math.min(
                                  geometry.xAt(
                                    sectionTop +
                                        s(ActivityPx.allEventsCurrentRuleTop) +
                                        index *
                                            s(ActivityPx.allEventsCurrentStep),
                                  ),
                                  leftInset +
                                      s(
                                        ActivityPx
                                            .allEventsCurrentWidths[index],
                                      ),
                                ),
                              ),
                              onTap: switch (item.open) {
                                final open? => () {
                                  back();
                                  open();
                                },
                                null => null,
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: sectionTop,
                    bottom: 0,
                    left: rightStart,
                    width: rightEnd - rightStart,
                    child: history,
                  ),
                  // r13-10: the calendar's month stands large beside the
                  // diagonal, over this month's count.
                  if (monthShown case final shown?)
                    Positioned(
                      right:
                          width -
                          geometry.xAt(box.maxHeight - s((60.0, 77.0))) +
                          s((18.0, 23.0)),
                      bottom: s((22.0, 28.0)),
                      child: ValueListenableBuilder<DateTime?>(
                        valueListenable: shown,
                        builder: (context, month, _) => month == null
                            ? const SizedBox.shrink()
                            : ActivityCalendarMonthMark(
                                month: month,
                                reader: reader,
                              ),
                      ),
                    ),
                  Positioned(top: 0, left: 0, right: 0, child: header),
                ],
              ),
      );
    },
  );
}

class _CurrentRow extends StatelessWidget {
  const _CurrentRow({
    required this.item,
    required this.inset,
    required this.edge,
    required this.onTap,
  });
  final ActivityCurrentItem item;
  final double inset, edge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final ruleInset = s(ActivityPx.allEventsCurrentRuleInset);
    final statusStyle = TextStyle(
      fontSize: s(ActivityPx.allEventsDetail),
      color: colors.textSecondary,
    );
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: s(ActivityPx.allEventsCurrentStep),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          inset - ruleInset,
          s(ActivityPx.allEventsCurrentRowPadTop),
          s(ActivityPx.allEventsSectionGap),
          s(ActivityPx.allEventsSectionGap),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              item.kind,
              style: TextStyle(
                fontSize: s(ActivityPx.allEventsCurrentMeta),
                color: colors.textSecondary,
              ),
            ),
            SizedBox(height: s(ActivityPx.allEventsTitleGap)),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: s(ActivityPx.allEventsCurrentTitle),
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
            if (item.cancelledEvent case final event?) ...[
              SizedBox(height: s(ActivityPx.allEventsStatusGap)),
              Text.rich(
                eventCancellation(context, event, statusStyle),
                style: statusStyle,
              ),
            ] else if (item.status case final status?) ...[
              SizedBox(height: s(ActivityPx.allEventsStatusGap)),
              Text(status, style: statusStyle),
            ],
          ],
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(left: ruleInset),
      child: SizedBox(
        key: ValueKey('activity-all-events-current:${item.id}'),
        width: edge - ruleInset,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: OrganizationActivityPalette.eventCurrentRule,
                width: s(ActivityPx.allEventsRule),
              ),
            ),
          ),
          child: onTap == null
              ? content
              : InkWell(onTap: onTap, child: content),
        ),
      ),
    );
  }
}

class _HistoryGlassGeometry {
  const _HistoryGlassGeometry(
    this.width,
    this.height,
    this.middle, {
    required this.footerTop,
  });
  final double width, height, footerTop;
  final bool middle;
  double get top => height * ActivityPx.allEventsGlassTop;
  // The page ends on the footer rule; the diagonal and glass end there too.
  double get bottom => footerTop;
  double get start =>
      width *
      (middle
          ? 1 - ActivityPx.middleDeckStart
          : ActivityPx.allEventsGlassStart);
  double get end =>
      width *
      (middle
          ? 1 -
                ActivityPx.middleDeckStart -
                (ActivityPx.middleDeckStart - ActivityPx.middleDeckEnd)
          : ActivityPx.allEventsGlassEnd);
  double xAt(double y) =>
      start + (end - start) * ((y - top) / (bottom - top)).clamp(0, 1);
}

class _HistoryGlass extends CustomPainter {
  const _HistoryGlass(
    this.geometry, {
    required this.stroke,
    required this.highlight,
  });
  final _HistoryGlassGeometry geometry;
  final double stroke, highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final top = geometry.top;
    final start = Offset(geometry.start, top);
    final end = Offset(geometry.end, geometry.bottom);
    final shape = Path()
      ..moveTo(0, top)
      ..lineTo(start.dx, start.dy)
      ..lineTo(end.dx, end.dy)
      ..lineTo(0, end.dy)
      ..close();
    canvas.drawPath(
      shape,
      Paint()
        ..shader = organizationActivityGlassGradient(
          Size(size.width, geometry.height),
        ).createShader(Rect.fromLTWH(0, 0, size.width, geometry.height)),
    );
    canvas.drawLine(
      Offset(0, top),
      start,
      Paint()
        ..color = activityGlassTopColor
        ..strokeWidth = highlight,
    );
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = OrganizationActivityPalette.eventClockLight
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_HistoryGlass oldDelegate) =>
      oldDelegate.stroke != stroke ||
      oldDelegate.highlight != highlight ||
      oldDelegate.geometry.width != geometry.width ||
      oldDelegate.geometry.height != geometry.height ||
      oldDelegate.geometry.middle != geometry.middle;
}
