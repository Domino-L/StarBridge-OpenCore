import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_time.dart';
import 'organization_poll.dart';

String pollClock(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

String pollMonthDay(DateTime date, [Locale? locale]) => activityString(
  locale,
  'activity.poll.spacedDate',
  {'month': activityDateMonth(date, locale), 'day': date.day},
);

String _range(DateTime start, DateTime end, Locale? locale) {
  final sameDay =
      start.year == end.year &&
      start.month == end.month &&
      start.day == end.day;
  return activityString(
    locale,
    sameDay ? 'activity.poll.sameDaySlot' : 'activity.poll.crossDaySlot',
    {
      'startDay': activityWeekday(start.weekday, locale),
      'startTime': pollClock(start),
      if (!sameDay) 'endDay': activityWeekday(end.weekday, locale),
      'endTime': pollClock(end),
    },
  );
}

String pollOptionLabel(
  PollOption option, {
  DateTime Function(DateTime)? wall,
  Locale? locale,
}) {
  final start = option.startsAt, end = option.endsAt;
  if (start == null || end == null) return option.label;
  return wall == null
      ? _range(start.toLocal(), end.toLocal(), locale)
      : _range(wall(start), wall(end), locale);
}

String? pollAuthorTime(
  PollOption option, {
  DateTime Function(DateTime)? wall,
  Locale? locale,
}) {
  final start = option.startsAt, end = option.endsAt, zone = option.timeZone;
  if (start == null || end == null || zone == null) return null;
  final offset = pollZoneOffset(zone);
  final view = wall?.call(start) ?? start.toLocal();
  if (offset == activityWallOffset(start, view) ||
      !view.isUtc && zone == view.timeZoneName) {
    return null;
  }
  return offset == null
      ? activityString(locale, 'activity.poll.authorZone', {'zone': zone})
      : activityString(locale, 'activity.poll.authorZoneRange', {
          'offset': pollOffset(offset),
          'range': _range(
            start.toUtc().add(offset),
            end.toUtc().add(offset),
            locale,
          ),
        });
}

Size pollTextSize(
  BuildContext context,
  Text text, {
  double width = double.infinity,
}) {
  final painter = _pollTextPainter(context, text)..layout(maxWidth: width);
  final size = painter.size;
  painter.dispose();
  return size;
}

TextPainter _pollTextPainter(BuildContext context, Text text) {
  final defaults = DefaultTextStyle.of(context);
  return TextPainter(
    text: TextSpan(
      style: defaults.style.merge(text.style),
      text: text.data,
      children: [?text.textSpan],
    ),
    textDirection: Directionality.of(context),
    locale: Localizations.maybeLocaleOf(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: text.maxLines ?? defaults.maxLines,
    textHeightBehavior:
        text.textHeightBehavior ??
        defaults.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context),
    ellipsis: text.overflow == TextOverflow.ellipsis ? '…' : null,
  );
}

({Size size, EdgeInsets padding}) _pollBandCount(
  BuildContext context,
  Text text,
) {
  final painter = _pollTextPainter(context, text)..layout();
  var bounds = Offset.zero & painter.size;
  // Rajdhani's tight line height can leave glyphs outside the paragraph box.
  for (final box in painter.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: painter.text!.toPlainText().length,
    ),
  )) {
    bounds = bounds.expandToInclude(box.toRect());
  }
  final padding = EdgeInsets.fromLTRB(
    -bounds.left,
    -bounds.top,
    bounds.right - painter.width,
    bounds.bottom - painter.height,
  );
  painter.dispose();
  return (size: bounds.size, padding: padding);
}

Text pollCountText(
  BuildContext context,
  int count,
  String? standing,
  double numberSize, {
  required bool compact,
}) {
  final s = ActivityMetrics.of(context);
  return Text.rich(
    TextSpan(
      text: '$count',
      children: [
        TextSpan(
          text: activityStringOf(
            context,
            standing == null
                ? 'activity.poll.voteSuffix'
                : 'activity.poll.voteSuffixStanding',
            {'count': count, 'standing': ?standing},
          ),
          style: TextStyle(
            fontSize: s(ActivityPx.small),
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
            // The UI family is Latin; without its fallback the CJK suffix lands on a
            // system font in the client and on missing glyphs in tests.
            fontFamilyFallback: Theme.of(context)
                .textTheme
                .bodyMedium
                ?.fontFamilyFallback,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
    style: TextStyle(
      fontFamily: 'Rajdhani',
      fontWeight: FontWeight.w700,
      fontSize: numberSize,
      height: compact ? 1 : .86,
    ),
    maxLines: 1,
    softWrap: false,
  );
}

String pollNamesPreview(PollOption option, [Locale? locale]) {
  final names = option.displayNames(locale).take(3).toList();
  return [
    names.join(activityNameSeparator(locale)),
    if (option.count > names.length)
      activityString(locale, 'activity.poll.namesTotal', {
        'count': option.count,
      }),
    if (!option.namesComplete)
      activityString(locale, 'activity.common.loading'),
  ].where((part) => part.isNotEmpty).join(' ');
}

Size _pollBandButtonSize(BuildContext context, String label) {
  final s = ActivityMetrics.of(context);
  final action = pollTextSize(
    context,
    Text(
      label,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: s(ActivityPx.buttonText),
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  return Size(
    action.width.ceilToDouble() + 2 * s(ActivityPx.buttonInset),
    math.max(s(ActivityPx.stageButtonHeight), action.height),
  );
}

double pollBandMinHeight(
  BuildContext context, {
  required List<PollOption> options,
  required String? Function(PollOption) standing,
  required bool Function(PollOption) selected,
  required bool editing,
  required bool names,
  required double fontSize,
  required double numberSize,
  required double minNumberSize,
  required double width,
  required double contentInset,
}) {
  final locale = Localizations.maybeLocaleOf(context);
  final wall = OrganizationActivityTime.of(context);
  double height = 0;
  for (final option in options) {
    final label = Text(
      pollOptionLabel(option, wall: wall, locale: locale),
      style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700),
    );
    final titleHeight = pollBandTitleHeight(
      context,
      label.style!,
      hasTime: pollAuthorTime(option, wall: wall, locale: locale) != null,
      hasNames: names && pollNamesPreview(option, locale).isNotEmpty,
    );
    final arrangement = pollBandArrangement(
      context,
      option: option,
      label: label,
      standing: standing(option),
      selected: selected(option),
      editing: editing,
      status: activityStringOf(context, 'activity.common.submitting'),
      safeRight: width + contentInset,
      contentInset: contentInset,
      numberSize: numberSize,
      minNumberSize: minNumberSize,
      titleHeight: titleHeight,
      height: double.infinity,
    );
    height = math.max(height, arrangement.contentHeight);
  }
  return height.ceilToDouble() + 8;
}

double pollBandTitleHeight(
  BuildContext context,
  TextStyle style, {
  required bool hasTime,
  required bool hasNames,
}) {
  final s = ActivityMetrics.of(context);
  final option = activityStringOf(context, 'activity.poll.option');
  final title = pollTextSize(context, Text('$option\n$option', style: style));
  final detail = pollTextSize(
    context,
    Text(option, style: TextStyle(fontSize: s(ActivityPx.small))),
  );
  return title.height +
      detail.height * ((hasTime ? 1 : 0) + (hasNames ? 1 : 0));
}

typedef PollBandArrangement = ({
  bool stacked,
  Text count,
  EdgeInsets countPadding,
  double left,
  double start,
  double contentHeight,
});

PollBandArrangement pollBandArrangement(
  BuildContext context, {
  required PollOption option,
  required Text label,
  required String? standing,
  required bool selected,
  required bool editing,
  required String status,
  required double safeRight,
  required double contentInset,
  required double numberSize,
  required double minNumberSize,
  required double titleHeight,
  required double height,
}) {
  final s = ActivityMetrics.of(context);
  final gap = s(ActivityPx.stageGap);
  final control = editing
      ? const Size(48, 48)
      : _pollBandButtonSize(context, status);
  final minLabel = math.min(
    pollTextSize(context, label).width,
    pollTextSize(
      context,
      Text(
        activityStringOf(context, 'activity.poll.option'),
        style: label.style,
      ),
    ).width.ceilToDouble(),
  );
  final preferred =
      contentInset +
      s(ActivityPx.stageCountStart) -
      (selected ? s(ActivityPx.stageSelectedCountShift) : 0);
  final start = contentInset + (editing ? control.width + gap : 0);
  double countLeft(Size size) => math.min(
    preferred,
    safeRight - (editing ? 0 : control.width + gap) - size.width,
  );
  bool stacks(double left) => left < start + minLabel + gap;
  Text countText(double size) =>
      pollCountText(context, option.count, standing, size, compact: false);
  var count = countText(numberSize);
  var measured = _pollBandCount(context, count);
  var left = countLeft(measured.size);
  final stackedHeight = stacks(left) ? titleHeight : 0.0;
  if (stacks(left) || stackedHeight + measured.size.height + 8 > height) {
    count = countText(minNumberSize);
    measured = _pollBandCount(context, count);
    left = countLeft(measured.size);
  }
  final stacked = stacks(left);
  final wraps =
      measured.size.width + control.width + gap > safeRight - contentInset;
  final controlsHeight = stacked && wraps
      ? measured.size.height + control.height
      : math.max(measured.size.height, control.height);
  return (
    stacked: stacked,
    count: count,
    countPadding: measured.padding,
    left: left,
    start: start,
    contentHeight: stacked
        ? titleHeight + controlsHeight
        : math.max(titleHeight, controlsHeight),
  );
}
