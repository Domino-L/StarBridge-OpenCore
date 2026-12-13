import 'package:flutter/services.dart';

import 'window_generation.dart';

/// A snapshot acknowledgement cannot consume a trade request after retirement.
Future<bool> sendSocialWindowSnapshot(
  WindowGeneration generation,
  MethodChannel channel,
  Map<String, Object?> snapshot,
) async {
  try {
    await generation.guarded(
      () => channel.invokeMethod<void>('snapshot', snapshot),
    );
    return true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
