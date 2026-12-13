import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_person.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_view.dart' show EventClock;
import 'organization_poll_band_layout.dart' show pollTextSize;

TextSpan _historyCount(
  BuildContext context,
  String key,
  int count,
  String value,
  TextStyle style,
) {
  final parts = activityStringOf(context, key, {
    'count': count,
  }).split('{number}');
  return TextSpan(
    children: [
      TextSpan(text: parts.first),
      TextSpan(text: value, style: style),
      TextSpan(text: parts.last),
    ],
  );
}

class EventHistoryRow extends StatelessWidget {
  const EventHistoryRow({
    required this.event,
    required this.past,
    required this.open,
    super.key,
  });
  final OrganizationEvent event;
  final bool past;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final wall = OrganizationActivityTime.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final start = wall(event.started);
    final number = TextStyle(
      fontFamily: 'Rajdhani',
      fontWeight: FontWeight.w700,
      fontSize: s(ActivityPx.allEventsNumber),
      color: colors.textPrimary,
    );
    final label = TextStyle(
      color: colors.textSecondary,
      fontSize: s(ActivityPx.allEventsLabel),
    );
    final day = Align(
      alignment: Alignment.centerRight,
      child: EventClock(
        '${start.day}'.padLeft(2, '0'),
        size: s(ActivityPx.eventListDay),
        stroke: s(ActivityPx.eventListStroke),
        dim: past,
        cancelled: event.cancelled,
        cancelledOpacity: 1,
      ),
    );
    final time = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(activityWeekday(start.weekday, locale), style: label),
        Text(activityClock(start), style: number),
      ],
    );
    final old = event.previousStart;
    final subtitle = old == null
        ? event.location
        : activityStringOf(context, 'activity.history.rescheduled', {
            'time': activityClock(wall(old)),
          });
    final title = Text(
      event.title,
      style: TextStyle(
        fontSize: s(ActivityPx.eventListTitle),
        fontWeight: FontWeight.w700,
        color: past
            ? colors.textPrimary.withValues(alpha: .8)
            : colors.textPrimary,
      ),
    );
    final detail = subtitle == null || subtitle.isEmpty
        ? null
        : Text(
            subtitle,
            style: label.copyWith(fontSize: s(ActivityPx.allEventsDetail)),
          );
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [title, ?detail],
    );
    final countStyle = label.copyWith(fontSize: s(ActivityPx.allEventsCount));
    final counts = Text.rich(
      TextSpan(
        style: countStyle,
        children: event.cancelled
            ? [eventCancellation(context, event, countStyle, schedule: false)]
            : [
                if (event.full)
                  _historyCount(
                    context,
                    'activity.history.full',
                    event.going,
                    '${event.going} / ${event.capacity}',
                    number,
                  )
                else
                  _historyCount(
                    context,
                    'activity.history.going',
                    event.going,
                    '${event.going}',
                    number,
                  ),
                if (event.declined > 0) ...[
                  const TextSpan(text: ' · '),
                  _historyCount(
                    context,
                    'activity.history.declined',
                    event.declined,
                    '${event.declined}',
                    number,
                  ),
                ],
              ],
      ),
    );
    return Opacity(
      opacity: event.cancelled ? .55 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: OrganizationActivityPalette.eventListRule,
              width: s(ActivityPx.allEventsRule),
            ),
          ),
        ),
        child: InkWell(
          onTap: open,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: s(ActivityPx.eventListRow)),
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: s(ActivityPx.allEventsRowPadding),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final scale =
                      (box.maxWidth / s(ActivityPx.allEventsListWidth)).clamp(
                        0.0,
                        1.0,
                      );
                  double column((double, double) size) => s(size) * scale;
                  final gap = column(ActivityPx.eventListGap);
                  const chevron = ExcludeSemantics(
                    child: StandardIcon(StandardIconSemantic.chevronRight),
                  );
                  final tabular =
                      box.maxWidth >= s(ActivityPx.allEventsTableMinWidth);
                  final dayWidth = s(ActivityPx.allEventsDayColumn);
                  final stackedGap = s(ActivityPx.allEventsSectionGap);
                  final descriptionWidth = tabular
                      ? column(ActivityPx.allEventsTitleColumn)
                      : (box.maxWidth - dayWidth - 2 * stackedGap)
                            .clamp(0.0, double.infinity)
                            .toDouble();
                  // Very long descriptions need the row's full width to
                  // keep individual paragraphs reachable in a short panel.
                  final longDescription =
                      pollTextSize(
                            context,
                            title,
                            width: descriptionWidth,
                          ).height +
                          (detail == null
                              ? 0
                              : pollTextSize(
                                  context,
                                  detail,
                                  width: descriptionWidth,
                                ).height) >
                      s(ActivityPx.eventListRow);
                  if (longDescription) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: stackedGap,
                      children: [
                        Row(
                          spacing: stackedGap,
                          children: [
                            SizedBox(width: dayWidth, child: day),
                            time,
                            Expanded(child: counts),
                            chevron,
                          ],
                        ),
                        description,
                      ],
                    );
                  }
                  if (!tabular) {
                    return Row(
                      spacing: s(ActivityPx.allEventsSectionGap),
                      children: [
                        SizedBox(
                          width: s(ActivityPx.allEventsDayColumn),
                          child: day,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [time, description, counts],
                          ),
                        ),
                        chevron,
                      ],
                    );
                  }
                  return Row(
                    spacing: gap,
                    children: [
                      SizedBox(
                        width: column(ActivityPx.allEventsDayColumn),
                        child: day,
                      ),
                      SizedBox(
                        width: column(ActivityPx.allEventsTimeColumn),
                        child: time,
                      ),
                      SizedBox(
                        width: column(ActivityPx.allEventsTitleColumn),
                        child: description,
                      ),
                      Expanded(child: counts),
                      SizedBox(
                        width: column(ActivityPx.allEventsChevronColumn),
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: s(ActivityPx.allEventsChevronInset),
                          ),
                          child: const Align(
                            alignment: Alignment.centerRight,
                            child: chevron,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
