import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_time.dart';
import 'organization_event_form_fields.dart';
import 'organization_event_view.dart';
import 'organization_holo.dart';
import 'organization_poll.dart';

String eventComposePollLabel(
  PollOption option, {
  required bool names,
  Locale? locale,
}) {
  final key = !names || option.displayNames(locale).isEmpty
      ? 'activity.poll.votes'
      : option.namesComplete
      ? 'activity.poll.votesWithNames'
      : 'activity.poll.votesLoadingNames';
  return activityString(locale, key, {
    'count': option.count,
    'names': option
        .displayNames(locale)
        .take(3)
        .join(activityNameSeparator(locale)),
  });
}

String eventComposePollTime(
  PollOption option, {
  required DateTime Function(DateTime) wall,
  Locale? locale,
}) {
  final startsAt = option.startsAt, endsAt = option.endsAt;
  if (startsAt == null || endsAt == null) return option.label;
  final start = wall(startsAt), end = wall(endsAt);
  final sameDay =
      start.year == end.year &&
      start.month == end.month &&
      start.day == end.day;
  return activityString(
    locale,
    sameDay ? 'activity.poll.sameDaySlot' : 'activity.poll.crossDaySlot',
    {
      'startDay': activityWeekday(start.weekday, locale),
      'startTime': activityClock(start),
      'endDay': activityWeekday(end.weekday, locale),
      'endTime': activityClock(end),
    },
  );
}

Widget eventComposeField(
  BuildContext context,
  String? label,
  String key,
  TextEditingController controller,
  bool disabled, {
  required int max,
  required ValueChanged<String> onChanged,
  int lines = 1,
  bool number = false,
  String? error,
  bool invalid = false,
}) => eventFormField(
  context,
  label,
  key,
  controller,
  enabled: !disabled,
  max: max,
  lines: lines,
  number: number,
  error: error,
  invalid: invalid,
  onChanged: onChanged,
);

ButtonStyle eventComposePrimaryStyle(BuildContext context) {
  final s = ActivityMetrics.of(context);
  final colors = context.tokens.colors;
  return FilledButton.styleFrom(
    shape: OrganizationHoloBorder(cut: s(ActivityPx.buttonCut)),
    foregroundColor: OrganizationActivityPalette.onAccent,
    backgroundColor: colors.accent,
    disabledBackgroundColor: OrganizationActivityPalette.eventDisabledFill,
    disabledForegroundColor: colors.textDisabled,
  );
}

class EventComposeDialog extends StatelessWidget {
  const EventComposeDialog({
    required this.editing,
    required this.title,
    required this.fields,
    required this.actions,
    this.destination,
    this.footerNote,
    this.destructiveAction,
    super.key,
  });

  final bool editing;
  final String title;
  final List<Widget> fields, actions;
  final String? destination, footerNote;
  final Widget? destructiveAction;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final gap = s(ActivityPx.eventComposeLabelTop);
    final width = s(
      editing ? ActivityPx.eventComposeEditWidth : ActivityPx.eventComposeWidth,
    );
    final hint = eventFormHintStyle(context);
    final actionGap = s(ActivityPx.eventComposeBarGap);
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, s(ActivityPx.eventComposeButtonHeight)),
      ),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: s(ActivityPx.eventComposeButtonPad)),
      ),
      // Keep the theme's family and CJK fallback; a bare TextStyle drops them.
      textStyle: WidgetStatePropertyAll(
        (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
          fontSize: s(ActivityPx.eventComposeButtonText),
        ),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return ActivityScheduleDialogViewport(
      child: Dialog(
        backgroundColor: OrganizationActivityPalette.dialogFill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(s(ActivityPx.eventComposeRadius)),
          side: const BorderSide(
            color: OrganizationActivityPalette.dialogBorder,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) => SizedBox(
            width: math.min(width, box.maxWidth),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                s(ActivityPx.eventComposePadX),
                s(ActivityPx.eventComposePadTop),
                s(ActivityPx.eventComposePadX),
                s(ActivityPx.eventComposePadBottom),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: CustomScrollView(
                      key: const Key('event-compose-form-scroll'),
                      primary: false,
                      clipBehavior: Clip.hardEdge,
                      shrinkWrap: true,
                      slivers: [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            spacing: gap,
                            children: [
                              Row(
                                spacing: gap,
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: TextStyle(
                                        fontSize: s(
                                          ActivityPx.eventComposeTitle,
                                        ),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  if (destination != null)
                                    Flexible(
                                      child: Text(
                                        destination!,
                                        textAlign: TextAlign.end,
                                        style: hint,
                                      ),
                                    ),
                                ],
                              ),
                              ...fields,
                            ],
                          ),
                        ),
                        // Add one field of clearance when the form needs scrolling.
                        SliverLayoutBuilder(
                          builder: (context, viewport) => SliverToBoxAdapter(
                            child: SizedBox(
                              height:
                                  viewport.precedingScrollExtent >
                                      viewport.viewportMainAxisExtent
                                  ? s(ActivityPx.eventComposeFieldHeight)
                                  : 0,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: s(ActivityPx.eventComposeBarMargin)),
                  DecoratedBox(
                    key: const Key('event-compose-footer'),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: OrganizationActivityPalette.divider,
                          width: s(ActivityPx.eventComposeBorder),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: s(ActivityPx.eventComposeBarPad),
                      ),
                      child: FilledButtonTheme(
                        data: FilledButtonThemeData(style: buttonStyle),
                        child: OutlinedButtonTheme(
                          data: OutlinedButtonThemeData(style: buttonStyle),
                          child: TextButtonTheme(
                            data: TextButtonThemeData(
                              style: buttonStyle.copyWith(
                                foregroundColor: WidgetStatePropertyAll(
                                  colors.textSecondary,
                                ),
                              ),
                            ),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final note = footerNote == null
                                    ? null
                                    : Text(footerNote!, style: hint);
                                if (box.maxWidth >= width * .75) {
                                  return Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    spacing: actionGap,
                                    children: [
                                      ?destructiveAction,
                                      if (note != null) Expanded(child: note),
                                      ...actions,
                                    ],
                                  );
                                }
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: actionGap,
                                  children: [
                                    ?note,
                                    OverflowBar(
                                      alignment: MainAxisAlignment.end,
                                      spacing: actionGap,
                                      overflowSpacing: actionGap,
                                      children: [
                                        ?destructiveAction,
                                        ...actions,
                                      ],
                                    ),
                                  ],
                                );
                              },
                            ),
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
      ),
    );
  }
}
