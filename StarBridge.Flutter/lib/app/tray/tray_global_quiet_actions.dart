import 'package:flutter/services.dart';

import '../global_quiet/global_quiet_source.dart';
import '../global_quiet/global_quiet_ui.dart';

Future<void> runTrayGlobalQuietAction(
  GlobalQuietSource? source,
  Map<Object?, Object?> arguments,
  Future<void> Function()? openSettings,
) async {
  if (source == null ||
      !source.available ||
      source.value.awaitingInitialEvaluation) {
    throw PlatformException(code: 'tray.unavailable');
  }
  switch (arguments['action']) {
    case 'quietOff':
      await source.turnOff();
    case 'quietSettings':
      if (openSettings == null) {
        throw PlatformException(code: 'tray.unavailable');
      }
      await openSettings();
    case 'quietOn':
      final duration = arguments['duration'];
      final remember = arguments['remember'];
      if (duration == null && remember == false) {
        await source.turnOn();
        return;
      }
      if (duration is! Map || remember is! bool) {
        throw PlatformException(code: 'tray.invalid_action');
      }
      await GlobalQuietSelection(
        _parseDuration(duration),
        remember: remember,
      ).activate(source);
    default:
      throw PlatformException(code: 'tray.invalid_action');
  }
}

GlobalQuietDuration _parseDuration(Map<Object?, Object?> fields) {
  final kind = fields['kind'];
  if (kind is String &&
      globalQuietPresets.contains(kind) &&
      fields.length == 1) {
    return GlobalQuietDuration.preset(kind);
  }
  final minutes = fields['minutes'];
  if (kind == 'minutes' &&
      fields.length == 2 &&
      minutes is int &&
      minutes >= 1 &&
      minutes <= 1440) {
    return GlobalQuietDuration.minutes(minutes);
  }
  final time = fields['time'];
  final day = fields['day'];
  if (kind == 'until' &&
      fields.length == 3 &&
      time is String &&
      RegExp(r'^(?:[01][0-9]|2[0-3]):[0-5][0-9]$').hasMatch(time) &&
      day is String &&
      (day == 'today' || day == 'tomorrow')) {
    return GlobalQuietDuration.until(time: time, day: day);
  }
  throw PlatformException(code: 'tray.invalid_action');
}
