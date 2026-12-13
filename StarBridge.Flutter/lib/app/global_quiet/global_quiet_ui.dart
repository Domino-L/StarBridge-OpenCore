import 'package:flutter/material.dart';

import '../localization/global_quiet_strings.dart';
import '../../platform/bridge/bridge_request_operation.dart';
import 'global_quiet_source.dart';

const globalQuietPresets = ['hours1', 'hours2', 'tomorrow8', 'untilOff'];

String quietClock(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

TimeOfDay quietTime(String time) => TimeOfDay(
  hour: int.parse(time.substring(0, 2)),
  minute: int.parse(time.substring(3)),
);

String quietDeadline(
  GlobalQuietCopy copy,
  DateTime until, {
  bool scheduled = false,
}) {
  final local = until.toLocal();
  return copy.text(
    scheduled ? 'scheduledUntil' : 'until',
    quietClock(local.hour, local.minute),
  );
}

Future<void> saveGlobalQuiet(
  GlobalQuietSource source, {
  GlobalQuietDuration? duration,
  Iterable<GlobalQuietSchedule>? schedules,
  bool? rallyException,
}) {
  final current = source.value;
  return source.save(
    expectedRevision: current.revision,
    defaultDuration: duration ?? current.defaultDuration,
    schedules: schedules ?? current.schedules,
    rallyException: rallyException ?? current.rallyException,
  );
}

String globalQuietSaveErrorKey(Object error) =>
    error is BridgeRemoteException && error.code == 'write_conflict'
    ? 'writeConflict'
    : 'failed';

class GlobalQuietSelection {
  const GlobalQuietSelection(this.duration, {this.remember = false});

  final GlobalQuietDuration duration;
  final bool remember;

  DateTime? deadline(DateTime now) {
    if (duration.minutes case final minutes?) {
      return now.add(Duration(minutes: minutes));
    }
    final clock = duration.time;
    if (clock == null) return null;
    final time = quietTime(clock);
    return DateTime(
      now.year,
      now.month,
      now.day + (duration.day == 'tomorrow' ? 1 : 0),
      time.hour,
      time.minute,
    );
  }

  Future<void> activate(GlobalQuietSource source) async {
    if (remember && duration.kind != 'until') {
      await saveGlobalQuiet(source, duration: duration);
    }
    await source.turnOn(duration);
  }
}

/// Carries the main engine's D3 source to settings routes.
class GlobalQuietUiScope extends InheritedWidget {
  const GlobalQuietUiScope({
    required this.source,
    required super.child,
    super.key,
  });

  final GlobalQuietSource source;

  static GlobalQuietSource? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlobalQuietUiScope>()?.source;

  @override
  bool updateShouldNotify(GlobalQuietUiScope oldWidget) =>
      !identical(source, oldWidget.source);
}
