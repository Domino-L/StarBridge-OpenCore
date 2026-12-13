import 'package:flutter/services.dart';

import 'window_generation.dart';

/// Lifecycle notifications use the same generation boundary as window RPCs.
Future<void> notifySocialWindow(
  WindowGeneration generation,
  MethodChannel channel,
  String method,
  Object? value,
) async {
  try {
    await generation.guarded(() => channel.invokeMethod<void>(method, value));
  } on PlatformException {
    /* No replay of writes. */
  } on MissingPluginException {
    /* Page fallback. */
  }
}
