import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/clock_field.dart';
import '../../shared/date_field.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_metrics.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

Widget eventFormLabel(BuildContext context, String label) => Text(
  label,
  style: eventFormHintStyle(context).copyWith(
    fontSize: ActivityMetrics.of(context)(ActivityPx.eventComposeLabel),
  ),
);

TextStyle eventFormHintStyle(BuildContext context, {Color? color}) => TextStyle(
  fontSize: ActivityMetrics.of(context)(ActivityPx.eventComposeSmall),
  color: color ?? context.tokens.colors.textSecondary,
);

Future<DateTime?> pickEventFormDate(
  BuildContext context, {
  required DateTime wall,
  required DateTime today,
  required DateTime eventStart,
  required bool start,
}) {
  const span = Duration(days: 90);
  final first = start
      ? (wall.isBefore(today) ? wall : today)
      : eventStart.subtract(span);
  final last = start ? today.add(span) : eventStart;
  // D546: the client's own date picker, not the system calendar.
  return showStarBridgeDatePicker(
    context,
    first: first,
    last: last,
    initial: wall.isBefore(first)
        ? first
        : wall.isAfter(last)
        ? last
        : wall,
    titleBuilder: (context) => activityStringOf(
      context,
      start ? 'activity.form.startDate' : 'activity.form.closeDate',
    ),
  );
}

Widget eventFormTime(
  BuildContext context,
  DateTime wall, {
  required DateTime today,
  required bool start,
  VoidCallback? pickDate,
  ValueChanged<String>? changeTime,
  ClockOption Function(int minutes)? describe,
  bool changed = false,
  bool invalid = false,
  Widget? detail,
}) {
  final s = ActivityMetrics.of(context);
  final colors = context.tokens.colors;
  final key = 'event-compose-${start ? 'start' : 'close'}';
  final locale = Localizations.maybeLocaleOf(context);
  final date = activityString(
    locale,
    wall.year == today.year
        ? 'activity.date.withWeekday'
        : 'activity.date.withYearWeekday',
    {
      'date': activityMonthDay(wall, locale),
      'weekday': activityWeekday(wall.weekday, locale),
      'year': wall.year,
    },
  );
  return LayoutBuilder(
    builder: (context, box) {
      final dateWidth = s(ActivityPx.eventComposeDateWidth);
      final timeWidth = s(ActivityPx.eventComposeTimeWidth);
      final gap = s(ActivityPx.eventComposeRowGap);
      final dateBox = _EventPickerField(
        key: Key('$key-date'),
        width: dateWidth,
        onPressed: pickDate,
        label: date,
        borderColor: invalid ? colors.danger : null,
      );
      final timeBox = EventTimeBox(
        key: Key('$key-time'),
        keyPrefix: key,
        minutes: wall.hour * 60 + wall.minute,
        onChanged: changeTime,
        describe: describe,
        borderColor: invalid
            ? colors.danger
            : changed
            ? colors.warning
            : null,
      );
      if (box.maxWidth >= dateWidth + timeWidth + gap * 2 + dateWidth &&
          detail != null) {
        return Row(
          spacing: gap,
          children: [
            dateBox,
            timeBox,
            Expanded(child: detail),
          ],
        );
      }
      return Wrap(
        spacing: gap,
        runSpacing: s(ActivityPx.eventComposeLabelGap),
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [dateBox, timeBox, ?detail],
      );
    },
  );
}

class EventTimeBox extends StatelessWidget {
  const EventTimeBox({
    required this.keyPrefix,
    required this.minutes,
    required this.onChanged,
    this.describe,
    this.borderColor,
    super.key,
  });

  final String keyPrefix;
  final int minutes;
  final ValueChanged<String>? onChanged;
  final ClockOption Function(int minutes)? describe;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final twelve = clockUses12Hour(context);
    String label(int value) => twelve
        ? MaterialLocalizations.of(context)
              .formatTimeOfDay(TimeOfDay(hour: value ~/ 60, minute: value % 60))
        : clockText(value);

    final options = [
      for (var value = 0; value < 1440; value += 15) value,
      if (minutes % 15 != 0) minutes,
    ]..sort();
    return PopupMenuButton<int>(
      enabled: onChanged != null,
      initialValue: minutes,
      position: PopupMenuPosition.under,
      onSelected: (value) => onChanged?.call(clockText(value)),
      itemBuilder: (context) => [
        for (final value in options)
          PopupMenuItem<int>(
            key: Key('$keyPrefix-time-$value'),
            value: value,
            enabled: describe?.call(value).enabled ?? true,
            child: Text(label(value)),
          ),
      ],
      // The popup owns pointer and keyboard activation for this field.
      child: _eventPickerContents(
        context,
        label(minutes),
        s(ActivityPx.eventComposeTimeWidth),
        enabled: onChanged != null,
        borderColor: borderColor,
      ),
    );
  }
}

class _EventPickerField extends StatelessWidget {
  const _EventPickerField({
    required this.width,
    required this.onPressed,
    required this.label,
    this.borderColor,
    super.key,
  });

  final double width;
  final VoidCallback? onPressed;
  final String label;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPressed,
    child: _eventPickerContents(
      context,
      label,
      width,
      enabled: onPressed != null,
      borderColor: borderColor,
    ),
  );
}

Widget _eventPickerContents(
  BuildContext context,
  String label,
  double width, {
  required bool enabled,
  Color? borderColor,
}) {
  final s = ActivityMetrics.of(context);
  final colors = context.tokens.colors;
  return Container(
    width: width,
    height: s(ActivityPx.eventComposeFieldHeight),
    alignment: AlignmentDirectional.centerStart,
    padding: EdgeInsets.symmetric(
      horizontal: s(ActivityPx.eventComposeFieldPad),
    ),
    decoration: BoxDecoration(
      color: OrganizationActivityPalette.fieldFill,
      borderRadius: BorderRadius.circular(
        s(ActivityPx.eventComposeFieldRadius),
      ),
      border: Border.all(
        color: borderColor ?? OrganizationActivityPalette.dialogBorder,
        width: s(
          borderColor == null
              ? ActivityPx.eventComposeBorder
              : ActivityPx.eventComposeActiveBorder,
        ),
      ),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: s(ActivityPx.eventComposeFieldText),
        color: enabled ? colors.textPrimary : colors.textDisabled,
      ),
    ),
  );
}

Widget eventFormField(
  BuildContext context,
  String? label,
  String key,
  TextEditingController controller, {
  required bool enabled,
  required int max,
  required ValueChanged<String> onChanged,
  int lines = 1,
  bool number = false,
  String? error,
  bool invalid = false,
}) {
  final s = ActivityMetrics.of(context);
  final colors = context.tokens.colors;
  final fieldHeight = s(ActivityPx.eventComposeFieldHeight);
  final fieldText = s(ActivityPx.eventComposeFieldText);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(s(ActivityPx.eventComposeFieldRadius)),
    borderSide: BorderSide(
      color: invalid || error != null
          ? colors.danger
          : OrganizationActivityPalette.dialogBorder,
      width: s(
        invalid || error != null
            ? ActivityPx.eventComposeActiveBorder
            : ActivityPx.eventComposeBorder,
      ),
    ),
  );
  final field = TextField(
    key: Key(key),
    controller: controller,
    enabled: enabled,
    maxLength: max,
    maxLines: lines,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    style: TextStyle(fontSize: fieldText, height: 1.3),
    decoration: InputDecoration(
      isDense: true,
      constraints: BoxConstraints(minHeight: fieldHeight),
      contentPadding: EdgeInsets.symmetric(
        horizontal: s(ActivityPx.eventComposeFieldPad),
        vertical: lines > 1
            ? s(ActivityPx.eventComposeNotesTop)
            : (fieldHeight - fieldText * 1.3) / 2,
      ),
      filled: true,
      fillColor: OrganizationActivityPalette.fieldFill,
      counterText: '',
      suffixText: number ? null : '${controller.text.characters.length}/$max',
      suffixStyle: eventFormHintStyle(context)
          .copyWith(fontSize: s(ActivityPx.eventComposeCounter)),
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: invalid || error != null
          ? border
          : border.copyWith(
              borderSide: BorderSide(
                color: colors.accent,
                width: s(ActivityPx.eventComposeActiveBorder),
              ),
            ),
    ),
    onChanged: onChanged,
    contextMenuBuilder: starBridgeTextContextMenu,
  );
  final input = lines > 1
      ? SizedBox(height: s(ActivityPx.eventComposeNotesHeight), child: field)
      : field;
  if (label == null && error == null) return input;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: s(ActivityPx.eventComposeLabelGap),
    children: [
      if (label != null) eventFormLabel(context, label),
      input,
      if (error != null)
        Text(error, style: eventFormHintStyle(context, color: colors.danger)),
    ],
  );
}
