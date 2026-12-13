import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

/// Bridge events after which the account page re-reads its snapshot.
///
/// `account.authorizationUpgradeChanged` (0.7.4, an old sign-in that lacks
/// scopes the current version asks for) only re-reads the account state; it
/// leaves the avatar cache alone.
const scopeUpgradeEvent = 'account.authorizationUpgradeChanged';

bool accountEventInvalidatesSnapshot(String name) => const {
  'account.changed',
  'account.avatarChanged',
  'account.presentationChanged',
  'personalProfile.changed',
  'bootstrap.invalidated',
  'gameIdentity.changed',
  scopeUpgradeEvent,
}.contains(name);

/// Login and logout replies may carry the Host's new control generation;
/// adopt it so later requests are not refused as stale.
void adoptAccountControlGeneration(
  BridgeClientSession session,
  BridgeEnvelope response,
) {
  final generation = response.payload['controlGeneration'];
  if (response.payload['schemaVersion'] == 1 &&
      generation is int &&
      generation > session.activeGeneration) {
    session.advanceGeneration(generation);
  }
}
