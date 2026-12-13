import '../../platform/bridge/bridge_client_session.dart';
import 'account_models.dart';

AccountHostSnapshot requireAccountActionSnapshot(
  AccountHostSnapshot? snapshot,
  BridgeClientSession session,
  int generation,
) {
  if (snapshot == null ||
      snapshot.generation != generation ||
      session.activeGeneration != generation) {
    throw BridgeStaleGenerationException(generation, session.activeGeneration);
  }
  return snapshot;
}
