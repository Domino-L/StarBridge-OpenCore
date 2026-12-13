import 'package:flutter/material.dart';

import '../../shared/time_picker_dialog.dart';
import '../../shared/date_field.dart';
import 'organization_activity_strings.dart';

/// The poll composer's date, then time, picker; null when either is
/// cancelled or the composer has gone. Moved out of
/// organization_poll_compose.dart unchanged (context menu step 6 kept that
/// file within 800 lines).
Future<DateTime?> pollPickDateTime(
  BuildContext context, {
  required DateTime first,
  DateTime? last,
}) async {
  // D546: the client's own date picker, not the system calendar.
  final date = await showStarBridgeDatePicker(
    context,
    first: first,
    initial: first,
    last: last ?? first.add(const Duration(days: 365)),
    titleBuilder: (context) =>
        activityStringOf(context, 'activity.picker.date'),
  );
  if (date == null || !context.mounted) return null;
  final time = await pollPickTime(
    context,
    initial: const TimeOfDay(hour: 20, minute: 0),
  );
  return time == null
      ? null
      : DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// A time of day in the client's one picker (D501): the shared hour and
/// minute lists in a small dialog, instead of the system clock face.
Future<TimeOfDay?> pollPickTime(
  BuildContext context, {
  required TimeOfDay initial,
}) => showStarBridgeTimePicker(
  context,
  initial: initial,
  keyPrefix: 'poll-time',
  titleBuilder: (context) => activityStringOf(context, 'activity.picker.time'),
  confirmBuilder: (context) =>
      activityStringOf(context, 'activity.common.confirm'),
);
