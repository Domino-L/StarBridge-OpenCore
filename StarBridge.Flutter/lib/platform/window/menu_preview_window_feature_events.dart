import 'package:flutter/services.dart';

import 'menu_feature_lease.dart';
import 'menu_feature_sessions.dart';
import 'menu_preview_window_port.dart';
import 'menu_profile_navigation.dart';

void dispatchMenuFeatureEvent(
  MethodCall call,
  int? generation,
  Map<String, MenuFeatureFactory> features,
  MenuFeatureSessions sessions,
) {
  final args = call.arguments;
  if (args is! Map ||
      args['opening'] != generation ||
      args['tool'] is! String ||
      !features.containsKey(args['tool'])) {
    return;
  }
  final tool = args['tool'] as String;
  if (call.method == 'featureVisible' && args['visible'] is bool) {
    if (args['visible'] == true) {
      sessions.obtain(tool);
    }
    sessions[tool]?.show(args['visible'] as bool);
  } else if (call.method == 'featureAction' &&
      args['key'] is String &&
      (args['key'] as String).length <= 64 &&
      args['value'] is String &&
      (args['value'] as String).length <= 2048) {
    if (tool == 'hud' && args['key'] == 'toggle' && args['value'] == '') {
      sessions.obtain(tool);
    }
    sessions[tool]?.act(args['key'] as String, args['value'] as String);
  }
}

Future<void> dispatchMenuProfileEvent(
  Object? arguments,
  int? generation,
  MenuFriendsReadLease? social,
  MenuCommsReadLease? communications,
  MenuFeatureSessions features,
  MenuProfilesReadLease Function(void Function(Map<String, Object?>))? profiles,
  MenuProfilesReadLease? current,
  MenuProfilesReadLease Function() obtain,
  void Function(Map<String, Object?>, {String method}) publish,
) async {
  if (arguments is! Map || !validMenuProfileWindow(arguments, generation)) {
    return;
  }
  final window = arguments['window'] as String;
  if (dispatchMenuProfileWindowAction(arguments, current)) return;
  if (arguments['action'] != 'open' || arguments['key'] is! String) return;
  final target = resolveMenuProfileTarget(
    arguments,
    social,
    communications,
    features.current,
  );
  if (target == null || profiles == null) {
    publish({'window': window, 'state': 'unavailable'}, method: 'profileView');
    return;
  }
  obtain().open(window, target);
}
