import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

/// A signed-out-safe home read. An account change ends the request in flight,
/// so it is asked once more under the new generation. Null means the read
/// failed: only the Host or the connection mode may say "offline".
Future<Map<String, dynamic>?> readHomeFeed(
  Future<BridgeEnvelope> Function() request,
) async {
  for (var again = true; ; again = false) {
    try {
      return (await request()).payload;
    } on BridgeStaleGenerationException {
      if (!again) return null;
    } on BridgeClientException {
      return null;
    }
  }
}

/// "Offline" while the connection mode is online can end without any event
/// (the network came back), so it is asked again soon.
Duration homeFeedInterval(Duration normal, {required bool offline}) =>
    offline ? const Duration(seconds: 30) : normal;
